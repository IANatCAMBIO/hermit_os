//
//  MPPluginRepository.h
//  MacPass
//
//  Created by Michael Starke on 04.12.17.
//  Copyright © 2017 HicknHack Software GmbH. All rights reserved.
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

NS_ASSUME_NONNULL_BEGIN

@import Foundation;

@class MPPluginRepositoryItem;

/*
 * MPPluginRepository — the plugins Vault knows, read from the plugin list
 * bundled in Vault (resources/plugins.json): which versions of each plugin
 * work with which versions of Vault. The plugin host checks every plugin
 * against it before loading it. Vault never downloads the list: MacPass's
 * online list does not know Vault's plugins.
 */
@interface MPPluginRepository : NSObject

@property (class, strong, readonly) MPPluginRepository *defaultRepository;
@property (nonatomic, copy, readonly) NSArray<MPPluginRepositoryItem *> *availablePlugins;

@end

NS_ASSUME_NONNULL_END
