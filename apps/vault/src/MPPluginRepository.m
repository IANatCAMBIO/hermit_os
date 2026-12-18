//
//  MPPluginRepository.m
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

#import "MPPluginRepository.h"
#import "MPPluginRepositoryItem.h"

/*
 * bundled_plugin_items — the plugin list bundled in Vault, parsed.
 *
 * Inputs: none
 *
 * Output: an item for every valid entry of plugins.json; empty if the file
 * is missing or is not a JSON array.
 */
static NSArray<MPPluginRepositoryItem *> *
bundled_plugin_items(void)
{
  NSURL *json_url = [NSBundle.mainBundle URLForResource:@"plugins" withExtension:@"json"];
  NSData *json_data = json_url ? [NSData dataWithContentsOfURL:json_url] : nil;
  id root = json_data ? [NSJSONSerialization JSONObjectWithData:json_data options:0 error:NULL] : nil;
  if(![root isKindOfClass:NSArray.class]) {
    return @[];
  }
  NSMutableArray<MPPluginRepositoryItem *> *items = [[NSMutableArray alloc] init];
  for(id entry in root) {
    if(![entry isKindOfClass:NSDictionary.class]) {
      continue;
    }
    MPPluginRepositoryItem *item = [MPPluginRepositoryItem pluginItemFromDictionary:entry];
    if(item.isValid) {
      [items addObject:item];
    }
  }
  return [items copy];
}

@implementation MPPluginRepository

/*
 * defaultRepository — the one repository, its list read on first use.
 *
 * Inputs: none
 * Output: the shared repository.
 */
+ (instancetype)defaultRepository {
  static MPPluginRepository *instance;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    instance = [[MPPluginRepository alloc] init];
  });
  return instance;
}

/*
 * init — reads the bundled plugin list.
 *
 * Inputs: none
 * Output: the repository.
 */
- (instancetype)init {
  self = [super init];
  if(self) {
    _availablePlugins = bundled_plugin_items();
  }
  return self;
}

@end
