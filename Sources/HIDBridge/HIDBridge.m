#import "HIDBridge.h"
#import <IOKit/hidsystem/IOHIDEventSystemClient.h>
#import <IOKit/hidsystem/IOHIDServiceClient.h>
#import <IOKit/hid/IOHIDLib.h>
#import <IOKit/hid/IOHIDUsageTables.h>
#include <sys/sysctl.h>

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
                @"builtIn": [builtIn isKindOfClass:[NSNumber class]] ? @([builtIn boolValue]) : @NO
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
