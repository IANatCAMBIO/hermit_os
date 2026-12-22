//
//  MPAutotypeDaemon.m
//  MacPass
//
//  Created by Michael Starke on 26.10.13.
//  Copyright (c) 2013 HicknHack Software GmbH. All rights reserved.
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

#import "MPAutotypeDaemon.h"
#import "MPAutotypeCandidateSelectionViewController.h"
#import "MPAutotypeCommand.h"
#import "MPAutotypeContext.h"
#import "MPAutotypeDelay.h"
#import "MPAutotypeDoctor.h"
#import "MPAutotypeEnvironment.h"
#import "MPAutotypePaste.h"
#import "MPDocument.h"
#import "MPDocumentWindowController.h"
#import "MPPasteBoardController.h"
#import "MPSettingsHelper.h"
#import "MPUserNotificationCenterDelegate.h"
#import "NSApplication+MPAdditions.h"

#import "DDHotKey+MacPassAdditions.h"
#import "DDHotKeyCenter.h"

#import "KeePassKit/KeePassKit.h"

#import <Carbon/Carbon.h>

/* How often Auto-Type asks its target to come to the front, and how long it waits, in seconds. */
static const NSUInteger activation_attempts = 2;
static const NSTimeInterval activation_timeout = 3.0;

@interface MPAutotypeDaemon ()

@property (nonatomic, strong) id unlock_token; /* the Auto-Type waiting for an unlock */
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, copy) NSData *hotKeyData;
@property (strong) DDHotKey *registredHotKey;

@property (strong) NSRunningApplication *previousApplication; // The application that was active before we got invoked
@property (assign) NSTimeInterval userActionRequested;
@property (strong) id applicationActivationObserver;
@property (nonatomic, readonly) BOOL hasNecessaryAutotypePermissions;
@end

/*
 * vault_activate — bring another application to the front for Auto-Type.
 * Since macOS 14 activation is cooperative: the active app (Vault, after
 * the user picked an entry) yields to the target, which is then asked to
 * activate; "ignoring other apps" no longer has any effect.
 *
 * Inputs:
 *   application — the application to bring to the front
 */
static void
vault_activate(NSRunningApplication *application)
{
  [NSApp yieldActivationToApplication:application];
  [application activateWithOptions:0];
}

@implementation MPAutotypeDaemon

#pragma mark -
#pragma mark Lifecylce

static MPAutotypeDaemon *_sharedInstance;

+ (instancetype)defaultDaemon {
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    _sharedInstance = [[MPAutotypeDaemon alloc] _init];
  });
  return _sharedInstance;
}

- (instancetype)init {
  return nil;
}

- (instancetype)_init {
  NSAssert(_sharedInstance == nil, @"Multiple initializations not allowed on singleton");
  self = [super init];
  if(self) {
    _enabled = NO;
    _userActionRequested = NSDate.distantPast.timeIntervalSinceReferenceDate;
    [self bind:NSStringFromSelector(@selector(enabled)) toObject:NSUserDefaultsController.sharedUserDefaultsController withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyEnableGlobalAutotype] options:nil];

    [self bind:NSStringFromSelector(@selector(hotKeyData)) toObject:NSUserDefaultsController.sharedUserDefaultsController withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyGlobalAutotypeKeyDataKey] options:nil];

    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(_didDeactivateApplication:) name:NSWorkspaceDidDeactivateApplicationNotification object:nil];
  }
  return self;
}

- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
  [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
  if(self.applicationActivationObserver) {
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self.applicationActivationObserver name:NSWorkspaceDidActivateApplicationNotification object:nil];
  }
  [self unbind:NSStringFromSelector(@selector(enabled))];
  [self unbind:NSStringFromSelector(@selector(hotKeyData))];
}

#pragma mark -
#pragma mark Properties

- (void)setEnabled:(BOOL)enabled {
  if(_enabled != enabled) {
    _enabled = enabled;
    self.enabled ? [self _registerHotKey] : [self _unregisterHotKey];
  }
}

- (void)setHotKeyData:(NSData *)hotKeyData {
  if(![_hotKeyData isEqualToData:hotKeyData]) {
    [self _unregisterHotKey];
    _hotKeyData = [hotKeyData copy];
    if(self.enabled) {
      [self _registerHotKey];
    }
  }
}

- (BOOL)hasNecessaryAutotypePermissions {
  return MPAutotypeDoctor.defaultDoctor.hasNecessaryAutotypePermissions;
}

#pragma mark -
#pragma mark Autotype Invocation
- (void)performAutotypeForEntry:(KPKEntry *)entry {
  [self performAutotypeForEntry:entry overrideSequence:nil];
}

- (void)performAutotypeForEntry:(KPKEntry *)entry overrideSequence:(NSString *)sequence {
  if(entry) {
    MPAutotypeEnvironment *env = [MPAutotypeEnvironment environmentWithTargetApplication:self.previousApplication entry:entry overrideSequence:sequence];
    [self _runAutotypeWithEnvironment:env];
  }
}

- (void)_didPressHotKey {
  MPAutotypeEnvironment *env = [MPAutotypeEnvironment environmentWithTargetApplication:NSWorkspace.sharedWorkspace.frontmostApplication entry:nil overrideSequence:nil];
  [self _runAutotypeWithEnvironment:env];
}

#pragma mark -
#pragma mark Autotype Execution
- (void)selectAutotypeContext:(MPAutotypeContext *)context forEnvironment:(MPAutotypeEnvironment *)environment {
  [self.matchSelectionWindow orderOut:self];
  self.matchSelectionWindow = nil;
  [self _runAutotypeWithEnvironment:environment forContext:context];
  if(environment.hidden) {
    [NSApplication.sharedApplication hide:nil];
    [self _setGhostModeForDocuments:NO];
  }
}

- (void)cancelAutotypeContextSelectionForEnvironment:(MPAutotypeEnvironment *)environment {
  [self.matchSelectionWindow orderOut:self];
  self.matchSelectionWindow = nil;
  if(environment.hidden) {
    [NSApplication.sharedApplication hide:nil];
    [self _setGhostModeForDocuments:NO];
  }
  if(environment.pid) {
    [self _orderApplicationToFront:environment.pid completionHandler:nil];
  }
}

/*
 * stop_waiting_for_unlock — forget the Auto-Type that waits for a database to be unlocked, if any.
 */
- (void)stop_waiting_for_unlock {
  if(self.unlock_token) {
    [NSNotificationCenter.defaultCenter removeObserver:self.unlock_token];
    self.unlock_token = nil;
  }
}

/*
 * run_after_unlock: — run Auto-Type once a database is unlocked. One request waits at a time: pressing
 * the hot key again replaces it, so the credentials are typed once.
 *
 * Inputs:
 *   environment — where to type
 */
- (void)run_after_unlock:(MPAutotypeEnvironment *)environment {
  [self stop_waiting_for_unlock];
  MPAutotypeDaemon *__weak welf = self;
  NSTimeInterval requested = NSDate.date.timeIntervalSinceReferenceDate;
  self.unlock_token = [NSNotificationCenter.defaultCenter addObserverForName:MPDocumentDidUnlockDatabaseNotification
                                                                      object:nil
                                                                       queue:NSOperationQueue.mainQueue
                                                                  usingBlock:^(NSNotification *notification) {
    [welf stop_waiting_for_unlock];
    [welf _runAutotypeAfterDatabaseUnlockWithEnvironment:environment requestedAt:requested];
  }];
}

- (void)_runAutotypeAfterDatabaseUnlockWithEnvironment:(MPAutotypeEnvironment *)environment requestedAt:(NSTimeInterval)requestTime {
  NSTimeInterval now = NSDate.date.timeIntervalSinceReferenceDate;
  if(now - requestTime > 30) {
    vault_post_notification(NSLocalizedString(@"AUTOTYPE_NOTIFICATION_TIMED_OUT_TITLE", "Title for the notification when the Autotype operation timed out"),
                            NSLocalizedString(@"AUTOTYPE_TIMED_OUT", "Notficication: Autotype timed out"),
                            MPUserNotificationTypeAutotypeFeedback,
                            nil);
  } else {
    [self _runAutotypeWithEnvironment:environment];
  }
}

- (void)_runAutotypeWithEnvironment:(MPAutotypeEnvironment *)env {
  if(env.isSelfTargeting) {
    return; // we do not want to target ourselves
  }

  if(!self.hasNecessaryAutotypePermissions) {
    vault_post_notification(NSLocalizedString(@"AUTOTYPE_NOTIFICATION_PERMISSIONS_MISSING_TITLE", "Title for autotype feedback on missing permissions"),
                            NSLocalizedString(@"AUTOTYPE_NOTIFICATION_MACPASS_IS_MISSING_PERMISSIONS", "Notification: Autotype failed, MacPass has not enough permissions to "
                                                                                                       "perform autotype"),
                            MPUserNotificationTypeRunAutotypeDoctor,
                            NSLocalizedString(@"SHOW_AUTOTYPE_DOCTOR", "Action button in Notification to show the Autotype Doctor"));
    return;
  }

  /* find autotype documents */
  /* front to back, then those without a window on screen, which Vault keeps in the menu bar */
  NSMutableOrderedSet<NSDocument *> *all = [NSMutableOrderedSet orderedSetWithArray:NSApp.orderedDocuments];
  [all addObjectsFromArray:NSDocumentController.sharedDocumentController.documents];
  NSArray *documents = all.array;
  /* No open document, inform the user and return without any action */
  if(documents.count == 0) {
    vault_post_notification(NSLocalizedString(@"AUTOTYPE_NOTIFICATION_NO_DOCUMENTS_TITLE", "Notification: Title for autotype feedback"),
                            NSLocalizedString(@"AUTOTYPE_NOTIFICATION_NO_DOCUMENTS_INFORMATIVE_TEXT", "Notification: Autotype failed, no documents are open"),
                            MPUserNotificationTypeAutotypeOpenDocumentRequest,
                            NSLocalizedString(@"OPEN_DOCUMENT", "Action button in Notification to open a document"));
    [self run_after_unlock:env];
    return; // Unlock should trigger autotype
  }

  NSPredicate *filterPredicate = [NSPredicate predicateWithBlock:^BOOL(id _Nonnull evaluatedObject, NSDictionary<NSString *, id> *_Nullable bindings) {
    MPDocument *document = evaluatedObject;
    return !document.encrypted;
  }];

  NSArray *unlockedDocuments = [documents filteredArrayUsingPredicate:filterPredicate];
  /* We look for all unlocked documents, if all open documents are locked, we
   * pop the front most and try to search again */
  if(unlockedDocuments.count == 0) {
    [NSApp activateIgnoringOtherApps:YES];
    [NSApp.mainWindow makeKeyAndOrderFront:self];
    /* show the actual document window to the user */
    MPDocument *document = documents.firstObject;
    [document showWindows];
    MPDocumentWindowController *wc = document.windowControllers.firstObject;
    [wc showPasswordInputWithMessage:NSLocalizedString(@"AUTOTYPE_MESSAGE_UNLOCK_DATABASE", @"Message displayed to the user to unlock the "
                                                                                            @"database to perform global autotype")];
    [self run_after_unlock:env];
    return; // wait for the unlock to happen
  }

  MPAutotypeContext *context = [self _autotypeContextForDocuments:documents withEnvironment:env];
  if(self.matchSelectionWindow) {
    return; // we present the match selection window, just return
  }
  if(!env.preferredEntry) {
    NSString *body;
    if(context) {
      body = [NSString stringWithFormat:NSLocalizedString(@"AUTOTYPE_NOTIFICATION_SINGLE_MATCH_FOR_%@", "Notification: Autotype found a single match "
                                                                                                                                "for %@ (string placeholder)."),
                                                                env.windowTitle];
    } else {
      body = [NSString stringWithFormat:NSLocalizedString(@"AUTOTYPE_NOTIFICATION_NO_MATCH_FOR_%@", "Noticiation: Autotype failed to find a match "
                                                                                                                            "for %@ (string placeholder)"),
                                                                env.windowTitle];
    }
    vault_post_notification(NSLocalizedString(@"AUTOTYPE_NOTIFICATION_MATCH_TITLE", "Notification: Title for autotype feedback"),
                            body,
                            MPUserNotificationTypeAutotypeFeedback,
                            nil);
  }
  [self _runAutotypeWithEnvironment:env forContext:context];
}

- (MPAutotypeContext *)_autotypeContextForDocuments:(NSArray<MPDocument *> *)documents withEnvironment:(MPAutotypeEnvironment *)environment {
  NSMutableArray *autotypeCandidates = [[NSMutableArray alloc] init];
  for(MPDocument *document in documents) {
    NSArray *contexts = [document autotypContextsForWindowTitle:environment.windowTitle preferredEntry:environment.preferredEntry];
    if(contexts) {
      [autotypeCandidates addObjectsFromArray:contexts];
    }
  }

  if(autotypeCandidates.count == 0) {
    return nil; // we did not find anything
  }
  /* present selection and return if more than one hit */
  if(autotypeCandidates.count > 1) {
    [self _presentCandiadates:autotypeCandidates forEnvironment:environment];
    return nil;
  }

  BOOL isGlobalAutotype = (environment.preferredEntry == nil);
  BOOL alwaysShowCandidateSelection = [NSUserDefaults.standardUserDefaults boolForKey:kMPSettingsKeyGloablAutotypeAlwaysShowCandidateSelection];

  /* present confirmation if set on global autotype */
  if(isGlobalAutotype && alwaysShowCandidateSelection) {
    [self _presentCandiadates:autotypeCandidates forEnvironment:environment];
    return nil;
  }
  /* return single hit */
  return autotypeCandidates.firstObject;
}

- (void)_runAutotypeWithEnvironment:(MPAutotypeEnvironment *)environment forContext:(MPAutotypeContext *)context {
  if(nil == environment) {
    return; // no environment to work in
  }
  if(nil == context) {
    return; // No context to work with
  }
  __weak MPAutotypeDaemon *welf = self;
  BOOL appIsFrontmost = [self _orderApplicationToFront:environment.pid
                                     completionHandler:^(BOOL success) {
                                       if(!success)
                                         return;
                                       [welf _runAutotypeWithEnvironment:environment forContext:context];
                                     }];
  if(!appIsFrontmost) {
    return; // We will get called back when the application is in front
  }

  [self run_commands:[MPAutotypeCommand commandsForContext:context] from:0 delay:0 environment:environment];
}

/*
 * run_commands:from:delay:environment: — type a sequence, one command per turn of the main queue: they
 * translate key events, which only the main thread may do. Stops as soon as another application is in
 * front, so that it does not get the rest of a password.
 *
 * Inputs:
 *   commands    — the sequence
 *   index       — the command to run now
 *   delay       — milliseconds to wait before every command, which {DELAY=x} sets
 *   environment — where to type
 */
- (void)run_commands:(NSArray<MPAutotypeCommand *> *)commands from:(NSUInteger)index delay:(NSUInteger)delay environment:(MPAutotypeEnvironment *)environment {
  if(index >= commands.count) {
    return;
  }
  MPAutotypeDelay *pause = [commands[index] isKindOfClass:MPAutotypeDelay.class] ? (MPAutotypeDelay *)commands[index] : nil;
  if(pause.isGlobal) {
    delay = pause.delay;
  }
  NSUInteger wait = delay + (pause && !pause.isGlobal ? pause.delay : 0);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
    if(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != environment.pid) {
      vault_post_notification(NSLocalizedStringWithDefaultValue(@"AUTOTYPE_STOPPED_TITLE", nil, NSBundle.mainBundle, @"Auto-Type stopped", @"Notification title: Auto-Type did not finish"),
                              NSLocalizedStringWithDefaultValue(@"AUTOTYPE_STOPPED_TEXT", nil, NSBundle.mainBundle, @"Another application came to the front.", @"Notification text: why Auto-Type did not finish"),
                              MPUserNotificationTypeAutotypeFeedback,
                              nil);
      return;
    }
    if(!pause) {
      [commands[index] execute];
    }
    /* re-hide after every command since this might have put us back up front */
    if(environment.hidden) {
      [NSApplication.sharedApplication hide:nil];
    }
    [self run_commands:commands from:index + 1 delay:delay environment:environment];
  });
}

#pragma mark -
#pragma mark Hotkey Registration
- (void)_registerHotKey {
  if(!self.hotKeyData) {
    return;
  }
  __weak MPAutotypeDaemon *welf = self;
  DDHotKeyTask aTask = ^(NSEvent *event) {
    [welf _didPressHotKey];
  };
  self.registredHotKey = [[DDHotKeyCenter sharedHotKeyCenter] registerHotKey:[DDHotKey hotKeyWithKeyData:self.hotKeyData task:aTask]];
}

- (void)_unregisterHotKey {
  if(self.registredHotKey) {
    [[DDHotKeyCenter sharedHotKeyCenter] unregisterHotKey:self.registredHotKey];
    self.registredHotKey = nil;
  }
}

- (void)_presentCandiadates:(NSArray *)candidates forEnvironment:(MPAutotypeEnvironment *)environment {
  if(!self.matchSelectionWindow) {
    self.matchSelectionWindow = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskResizable | NSWindowStyleMaskNonactivatingPanel | NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    self.matchSelectionWindow.level = kCGAssistiveTechHighWindowLevel;
    MPAutotypeCandidateSelectionViewController *vc = [[MPAutotypeCandidateSelectionViewController alloc] init];
    vc.candidates = candidates;
    vc.environment = environment;
    self.matchSelectionWindow.collectionBehavior |= (NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorMoveToActiveSpace | NSWindowCollectionBehaviorTransient);
    self.matchSelectionWindow.contentViewController = vc;
  }
  [self.matchSelectionWindow center];
  [self.matchSelectionWindow makeKeyAndOrderFront:nil];
  if(environment.hidden) {
    [self _setGhostModeForDocuments:YES];
  }
}

- (void)_setGhostModeForDocuments:(BOOL)isGhostWindow {
  for(NSDocument *document in NSApplication.sharedApplication.orderedDocuments) {
    for(NSWindowController *wc in document.windowControllers) {
      wc.window.alphaValue = isGhostWindow ? 0.0 : 1.0;
      wc.window.ignoresMouseEvents = isGhostWindow;
    }
  }
}

#pragma mark -
#pragma mark NSApplication Notifications
- (void)_didDeactivateApplication:(NSNotification *)notification {
  NSDictionary *userInfo = notification.userInfo;
  self.previousApplication = userInfo[NSWorkspaceApplicationKey];
}

#pragma mark -
#pragma mark Application information
/*
 * _orderApplicationToFront:completionHandler: — bring an application to the front. The wait for it
 * ends after activation_attempts tries, activation_timeout seconds or when it quits, so nothing is
 * typed when it comes to the front by itself later on.
 *
 * Inputs:
 *   processIdentifier — the application
 *   completionHandler — called once on the main queue with whether it came to the front, unless it
 *                       was there already; may be nil
 *
 * Output: YES when it is in front already.
 */
- (BOOL)_orderApplicationToFront:(pid_t)processIdentifier completionHandler:(void (^_Nullable)(BOOL success))completionHandler {
  NSRunningApplication *runningApplication = [NSRunningApplication runningApplicationWithProcessIdentifier:processIdentifier];
  NSRunningApplication *frontApplication = NSWorkspace.sharedWorkspace.frontmostApplication;
  if(frontApplication.processIdentifier == processIdentifier) {
    return YES;
  }

  NSNotificationCenter *__weak nc = NSWorkspace.sharedWorkspace.notificationCenter;
  id __block didActivateToken = nil;
  NSUInteger __block attempts_left = activation_attempts;
  void (^finish)(BOOL) = ^(BOOL success) {
    if(!didActivateToken) {
      return; // finished already
    }
    [nc removeObserver:didActivateToken];
    didActivateToken = nil;
    if(completionHandler) {
      completionHandler(success);
    }
  };
  didActivateToken = [nc addObserverForName:NSWorkspaceDidActivateApplicationNotification
                                     object:nil
                                      queue:NSOperationQueue.mainQueue
                                 usingBlock:^(NSNotification *notification) {
                                   NSRunningApplication *activatedApplication = notification.userInfo[NSWorkspaceApplicationKey];
                                   if(activatedApplication.processIdentifier == processIdentifier) {
                                     finish(YES);
                                   } else if(attempts_left > 1 && !runningApplication.terminated) {
                                     attempts_left--;
                                     vault_activate(runningApplication);
                                   } else {
                                     NSLog(@"Target application %@ did not come to the front", runningApplication);
                                     finish(NO);
                                   }
                                 }];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(activation_timeout * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    finish(NO);
  });
  vault_activate(runningApplication);
  return NO;
}
@end
