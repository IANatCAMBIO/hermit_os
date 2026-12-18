/*
 * vault_api — the parts of MacPass 0.8 and its KeePassKit the plugin
 * uses, declared here because neither ships headers with the app.  The
 * classes are MacPass's own, kept by Vault and found in the running app
 * when the plugin loads, so the names are Apple-style.  MPPlugin is its published plugin
 * interface; the rest is internal, so every class and selector is checked
 * before use (vault_api_present in the plugin).
 */

#import <Cocoa/Cocoa.h>

@class MPPluginHost;

/* The class every MacPass plugin derives from.                             */
@interface MPPlugin : NSObject
- (instancetype)initWithPluginHost:(MPPluginHost *)host;
@end

@interface KPKEntry : NSObject
@property (nonatomic, readonly, copy) NSUUID   *uuid;
@property (nonatomic, copy)           NSString *title;
@property (nonatomic, readonly)       BOOL      isTrashed;
@property (nonatomic, readonly)       BOOL      isUserTemplate;
@property (nonatomic, readonly)       BOOL      hasTimeOTP;
@property (nonatomic, readonly)       BOOL      hasSteamOTP;
@property (nonatomic, readonly, copy) NSArray  *attributes;
- (NSString *)evaluatedValueForAttributeWithKey:(NSString *)key;
@end

/* KPKTimeOTPGenerator, and KPKSteamOTPGenerator, its subclass.             */
@interface KPKTimeOTPGenerator : NSObject
@property NSTimeInterval time;
@property (nonatomic, readonly, copy) NSString *string;
- (instancetype)initWithAttributes:(NSArray *)attributes;
@end

@interface MPDocument : NSDocument
@property (nonatomic, readonly) BOOL encrypted;
- (NSArray<KPKEntry *> *)allEntries;
@end
