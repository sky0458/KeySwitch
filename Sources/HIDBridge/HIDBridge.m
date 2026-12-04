#import "HIDBridge.h"
#import <IOKit/hidsystem/IOHIDEventSystemClient.h>
#import <IOKit/hidsystem/IOHIDServiceClient.h>
#import <IOKit/hid/IOHIDLib.h>
#import <IOKit/hid/IOHIDUsageTables.h>
#include <sys/sysctl.h>
#import <IOKit/IOKitLib.h>

static NSString *const mappingKey = @"UserKeyMapping";
static NSString *const sourceKey = @"HIDKeyboardModifierMappingSrc";
static NSString *const destinationKey = @"HIDKeyboardModifierMappingDst";

BOOL KSHasInputPermission(void) {
    return IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted;
}
BOOL KSRequestInputPermission(void) {
    return IOHIDRequestAccess(kIOHIDRequestTypeListenEvent);
}
NSString *KSBootID(void) {
    char value[128] = {0};
    size_t size = sizeof(value) - 1;
    if (sysctlbyname("kern.bootsessionuuid", value, &size, NULL, 0) != 0) return nil;
    return [NSString stringWithUTF8String:value];
}

static BOOL isKeyboard(IOHIDServiceClientRef service) {
    return IOHIDServiceClientConformsTo(service, kHIDPage_GenericDesktop, kHIDUsage_GD_Keyboard);
}
static NSNumber *registryID(IOHIDServiceClientRef service) {
    CFTypeRef value = IOHIDServiceClientGetRegistryID(service);
    if (!value || CFGetTypeID(value) != CFNumberGetTypeID()) return nil;
    return (__bridge NSNumber *)value;
}
static id property(IOHIDServiceClientRef service, NSString *key) {
    CFTypeRef value = IOHIDServiceClientCopyProperty(service, (__bridge CFStringRef)key);
    if (!value) return nil;
#if __has_feature(objc_arc)
    return CFBridgingRelease(value);
#else
    return [(__bridge id)value autorelease];
#endif
}
static id typedProperty(IOHIDServiceClientRef service, NSString *key, Class type) {
    id value = property(service, key);
    return [value isKindOfClass:type] ? value : [NSNull null];
}
static BOOL validMapping(id value) {
    if (![value isKindOfClass:[NSArray class]]) return NO;
    for (id item in value) {
        if (![item isKindOfClass:[NSDictionary class]] || [item count] != 2 ||
            ![item[sourceKey] isKindOfClass:[NSNumber class]] ||
            ![item[destinationKey] isKindOfClass:[NSNumber class]]) return NO;
    }
    return YES;
}
static IOHIDServiceClientRef findKeyboard(CFArrayRef services, uint64_t wanted) {
    if (!services) return NULL;
    for (CFIndex i = 0; i < CFArrayGetCount(services); i++) {
        IOHIDServiceClientRef service = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, i);
        NSNumber *identifier = registryID(service);
        if (identifier && identifier.unsignedLongLongValue == wanted && isKeyboard(service)) return service;
    }
    return NULL;
}

NSData *KSKeyboardList(void) {
    if (!KSHasInputPermission()) return nil;
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault);
    if (!client) return nil;
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    NSMutableArray *result = [NSMutableArray array];
    if (services) {
        for (CFIndex i = 0; i < CFArrayGetCount(services); i++) {
            IOHIDServiceClientRef service = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, i);
            if (!isKeyboard(service)) continue;
            NSNumber *identifier = registryID(service);
            if (!identifier) continue;
            id product = property(service, @"Product");
            id transport = property(service, @"Transport");
            id builtIn = property(service, @"Built-In");
            [result addObject:@{
                @"id": identifier,
                @"name": [product isKindOfClass:[NSString class]] ? product : @"Unknown keyboard",
                @"transport": [transport isKindOfClass:[NSString class]] ? transport : @"Unknown",
                @"builtIn": [builtIn isKindOfClass:[NSNumber class]] ? @([builtIn boolValue]) : @NO,
                @"vendorID": typedProperty(service, @"VendorID", [NSNumber class]),
                @"productID": typedProperty(service, @"ProductID", [NSNumber class]),
                @"serial": typedProperty(service, @"SerialNumber", [NSString class]),
                @"locationID": typedProperty(service, @"LocationID", [NSNumber class])
            }];
        }
    }
    NSData *json = services ? [NSJSONSerialization dataWithJSONObject:result options:0 error:NULL] : nil;
    if (services) CFRelease(services);
    CFRelease(client);
    return json;
}

NSData *KSReadMapping(uint64_t identifier) {
    if (!KSHasInputPermission()) return nil;
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault);
    if (!client) return nil;
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    IOHIDServiceClientRef service = findKeyboard(services, identifier);
    NSData *json = nil;
    if (service) {
        id value = property(service, mappingKey);
        if (!value) value = @[];
        if (validMapping(value) && KSHasInputPermission()) {
            json = [NSJSONSerialization dataWithJSONObject:value options:0 error:NULL];
        }
    }
    if (services) CFRelease(services);
    CFRelease(client);
    return json;
}

BOOL KSWriteMapping(uint64_t identifier, NSData *json) {
    if (!KSHasInputPermission()) return NO;
    id value = [NSJSONSerialization JSONObjectWithData:json options:0 error:NULL];
    if (!validMapping(value)) return NO;
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault);
    if (!client) return NO;
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    IOHIDServiceClientRef service = findKeyboard(services, identifier);
    BOOL result = service && IOHIDServiceClientSetProperty(service, (__bridge CFStringRef)mappingKey, (__bridge CFArrayRef)value);
    if (services) CFRelease(services);
    CFRelease(client);
    return result;
}

static IOHIDManagerRef watcher = NULL;
static void deviceChanged(void *context, IOReturn result, void *sender, IOHIDDeviceRef device) {
    if (result == kIOReturnSuccess) {
        [[NSNotificationCenter defaultCenter] postNotificationName:@"KeySwitchHIDChanged" object:nil];
    }
}
BOOL KSStartDeviceObserver(void) {
    if (watcher) return YES;
    if (!KSHasInputPermission()) return NO;
    watcher = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);
    if (!watcher) return NO;
    NSDictionary *matching = @{@"DeviceUsagePage": @(kHIDPage_GenericDesktop), @"DeviceUsage": @(kHIDUsage_GD_Keyboard)};
    IOHIDManagerSetDeviceMatching(watcher, (__bridge CFDictionaryRef)matching);
    IOHIDManagerRegisterDeviceMatchingCallback(watcher, deviceChanged, NULL);
    IOHIDManagerRegisterDeviceRemovalCallback(watcher, deviceChanged, NULL);
    IOHIDManagerScheduleWithRunLoop(watcher, CFRunLoopGetMain(), kCFRunLoopDefaultMode);
    IOReturn status = IOHIDManagerOpen(watcher, kIOHIDOptionsTypeNone);
    if (status != kIOReturnSuccess) { KSStopDeviceObserver(); return NO; }
    return YES;
}
void KSStopDeviceObserver(void) {
    if (!watcher) return;
    IOHIDManagerUnscheduleFromRunLoop(watcher, CFRunLoopGetMain(), kCFRunLoopDefaultMode);
    IOHIDManagerClose(watcher, kIOHIDOptionsTypeNone);
    CFRelease(watcher); watcher = NULL;
}
BOOL KSRegistryServiceAbsent(uint64_t identifier) {
    if (!KSHasInputPermission()) return NO;
    CFMutableDictionaryRef matching = IORegistryEntryIDMatching(identifier);
    if (!matching) return NO;
    io_iterator_t iterator = IO_OBJECT_NULL;
    kern_return_t status = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator);
    if (status != KERN_SUCCESS || iterator == IO_OBJECT_NULL) return NO;
    io_object_t entry = IOIteratorNext(iterator);
    BOOL absent = entry == IO_OBJECT_NULL && IOIteratorIsValid(iterator);
    if (entry) IOObjectRelease(entry);
    IOObjectRelease(iterator);
    return absent && KSHasInputPermission();
}
