//
//  MPOpenURLHandler.m
//  MacPass
//
//  Created by Michael Starke on 11.11.21.
//  Copyright © 2021 HicknHack Software GmbH. All rights reserved.
//

#import "MPOpenURLHandler.h"

#import "MPSettingsHelper.h"

@implementation MPOpenURLHandler

static MPOpenURLHandler *_defaultInstance;

+ (MPOpenURLHandler *)sharedHandler {
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    _defaultInstance = [[MPOpenURLHandler alloc] _init];
  });
  return _defaultInstance;
}

- (instancetype)init {
  return _defaultInstance;
}

- (NSArray<NSString *>*)privateBrowsingArgsForBundleId:(NSString *)bundleId {
  
  static NSDictionary *privateBrowsingArgs;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    privateBrowsingArgs = @{ @"com.google.Chrome" : @[@"--incognito"] };
  });
  return privateBrowsingArgs[bundleId];
}


- (instancetype)_init {
  NSAssert(_defaultInstance == nil, @"Multiple instances of %@ not allowed!", self.className);
  self = [super init];
  return self;
}

/*
 * openURL: — open an entry's URL: in the browser chosen in Preferences
 * (in its private mode, for browsers that have one, when that setting is
 * on), else in the default browser. A URL without a scheme gets http://.
 * The browser opens asynchronously; if the chosen one fails, the default
 * one is tried.
 *
 * Inputs:
 *   url — the URL as the entry stores it
 */
- (void)openURL:(NSString *)url {
  NSURL *webURL = [NSURL URLWithString:url];
  NSString *scheme = webURL.scheme;
  if(!scheme) {
    webURL = [NSURL URLWithString:[NSString stringWithFormat:@"http://%@", url]];
  }

  void (^open_in_default_browser)(void) = ^{
    if(![NSWorkspace.sharedWorkspace openURL:webURL]) {
      NSLog(@"An entry's URL could not be opened");
    }
  };

  NSString *browserBundleID = [NSUserDefaults.standardUserDefaults stringForKey:kMPSettingsKeyBrowserBundleId];
  NSURL *browserApplicationURL = browserBundleID ? [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:browserBundleID] : nil;
  if(!browserApplicationURL) {
    open_in_default_browser();
    return;
  }
  NSWorkspaceOpenConfiguration *configuration = [NSWorkspaceOpenConfiguration configuration];
  configuration.arguments = [self _launchArgumentsForBrowserBundleID:browserBundleID];
  [NSWorkspace.sharedWorkspace openURLs:@[webURL]
                   withApplicationAtURL:browserApplicationURL
                          configuration:configuration
                      completionHandler:^(NSRunningApplication *app, NSError *error) {
    if(!app) {
      dispatch_async(dispatch_get_main_queue(), open_in_default_browser);
    }
  }];
}

- (BOOL)supportsPrivateBrowsingForBundleId:(NSString *)bundleId {
  return (nil != [self privateBrowsingArgsForBundleId:bundleId]);
}

- (NSArray<NSString *>*)_launchArgumentsForBrowserBundleID:(NSString *)bundleId {
  BOOL usePrivateBrowsing = [NSUserDefaults.standardUserDefaults boolForKey:kMPSettingsKeyUsePrivateBrowsingWhenOpeningURLs];
  NSMutableArray<NSString *> *args = [[NSMutableArray alloc] init];
  if(usePrivateBrowsing) {
    NSArray<NSString *>* privateArgs = [self privateBrowsingArgsForBundleId:bundleId];
    if(privateArgs) {
      [args addObjectsFromArray:privateArgs];
    }
  }
  return [args copy];
}

@end
