//go:build darwin && cgo

#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import "state.h"

static NSMutableDictionary *query(const char *key) {
    NSMutableDictionary *q = [NSMutableDictionary dictionaryWithDictionary:@{
        (id)kSecClass: (id)kSecClassGenericPassword,
        (id)kSecAttrService: @"dev.terrytan.Fommi.tailnet-node.v1",
        (id)kSecAttrSynchronizable: @NO
    }];
    if (key) q[(id)kSecAttrAccount] = [NSString stringWithUTF8String:key];
    return q;
}

// Negative results distinguish a missing item from an inaccessible Keychain.
int fommiReadState(const char *key, void **out) {
    @autoreleasepool {
        NSMutableDictionary *q = query(key);
        q[(id)kSecReturnData] = @YES;
        q[(id)kSecMatchLimit] = (id)kSecMatchLimitOne;
        CFTypeRef item = NULL;
        OSStatus status = SecItemCopyMatching((CFDictionaryRef)q, &item);
        if (status == errSecItemNotFound) return -1;
        if (status != errSecSuccess || !item) return -2;
        CFIndex size = CFDataGetLength((CFDataRef)item);
        if (size < 0 || size > 16777216 || !(*out = malloc(size ?: 1))) {
            CFRelease(item);
            return -2;
        }
        if (size) memcpy(*out, CFDataGetBytePtr((CFDataRef)item), size);
        CFRelease(item);
        return (int)size;
    }
}

int fommiWriteState(const char *key, const void *data, size_t size) {
    @autoreleasepool {
        NSMutableDictionary *q = query(key);
        NSDictionary *value = @{(id)kSecValueData: [NSData dataWithBytes:data length:size]};
        OSStatus status = SecItemUpdate((CFDictionaryRef)q, (CFDictionaryRef)value);
        if (status == errSecItemNotFound) {
            [q addEntriesFromDictionary:value];
            q[(id)kSecAttrAccessible] = (id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly;
            status = SecItemAdd((CFDictionaryRef)q, NULL);
        }
        return status == errSecSuccess;
    }
}

int fommiDeleteState(const char *key) {
    @autoreleasepool {
        OSStatus status = SecItemDelete((CFDictionaryRef)query(key));
        return status == errSecSuccess || status == errSecItemNotFound;
    }
}
