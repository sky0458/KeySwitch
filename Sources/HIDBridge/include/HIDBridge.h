#import <Foundation/Foundation.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN
BOOL KSHasInputPermission(void);
BOOL KSRequestInputPermission(void);
NSString * _Nullable KSBootID(void);
NSData * _Nullable KSKeyboardList(void);
NSData * _Nullable KSReadMapping(uint64_t registryID);
BOOL KSWriteMapping(uint64_t registryID, NSData *json);
NS_ASSUME_NONNULL_END
