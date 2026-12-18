//
//  MPPluginRepositoryItem.h
//  MacPass
//
//  Created by Michael Starke on 08.03.18.
//  Copyright © 2018 HicknHack Software GmbH. All rights reserved.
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

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class MPPluginVersionComparator;

@interface MPPluginRepositoryItem : NSObject

@property (copy,readonly, nullable) NSString *bundleIdentifier;

/* An item is valid when it names a plugin by its bundle identifier. */
@property (readonly, nonatomic, getter=isValid) BOOL valid;

+ (instancetype)pluginItemFromDictionary:(NSDictionary *)dict;
- (instancetype)initWithDictionary:(NSDictionary *)dict;
/*
 * isPluginVersion:compatibleWithHostVersion: — does the list say this
 * version of the plugin works with this version of Vault?  The host's
 * version is passed in rather than read from MPPluginHost, which calls
 * this while it is still being made: asking MPPluginHost.sharedHost from
 * here would re-enter its dispatch_once and crash.
 *
 * Inputs:
 *   pluginVersion — the plugin's CFBundleShortVersionString
 *   hostVersion   — Vault's CFBundleShortVersionString (MPPluginHost.version)
 *
 * Output:
 *   YES when exactly one listed version matches pluginVersion and it allows
 *   hostVersion; NO otherwise, or when either version is nil.
 */
- (BOOL)isPluginVersion:(NSString *)pluginVersion compatibleWithHostVersion:(NSString *)hostVersion;

@end

NS_ASSUME_NONNULL_END
