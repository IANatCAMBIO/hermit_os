//
//  MPEntrySearch.m
//  MacPass
//
//  Created by Michael Starke on 26.06.14.
//  Copyright (c) 2014 HicknHack Software GmbH. All rights reserved.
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

#import "MPEntrySearchContext.h"
#import "MPSettingsHelper.h"

@implementation MPEntrySearchContext

+ (BOOL)supportsSecureCoding {
  return YES;
}

+ (instancetype)defaultContext {
  return [[MPEntrySearchContext alloc] init];
}

+ (instancetype)userContext {
  NSData *data = [NSUserDefaults.standardUserDefaults dataForKey:kMPSettingsKeyEntrySearchFilterContext];
  MPEntrySearchContext *context = data ? [NSKeyedUnarchiver unarchivedObjectOfClass:MPEntrySearchContext.class fromData:data error:nil] : nil;
  return context ?: [self defaultContext];
}

- (instancetype)init {
  self = [self initWithString:nil flags:MPEntrySearchTitles|MPEntrySearchUsernames];
  return self;
}

- (instancetype)initWithString:(NSString *)searchString flags:(MPEntrySearchFlags)flags {
  self = [super init];
  if(self) {
    _searchFlags = flags;
    _searchString = [searchString copy];
  }
  return self;

}

#pragma mark NSSecureCoding
/* Only the flags: what is searched for can be a password, and stays out of the preferences. */
- (void)encodeWithCoder:(NSCoder *)aCoder {
  [aCoder encodeInteger:self.searchFlags forKey:NSStringFromSelector(@selector(searchFlags))];
}

- (instancetype)initWithCoder:(NSCoder *)aDecoder {
  return [self initWithString:nil flags:[aDecoder decodeIntegerForKey:NSStringFromSelector(@selector(searchFlags))]];
}

#pragma mark NSCopying
- (id)copyWithZone:(NSZone *)zone {
  return [[MPEntrySearchContext alloc] initWithString:self.searchString flags:self.searchFlags];
}

- (void)setSearchFlags:(NSInteger)searchFlags {
  if(_searchFlags != searchFlags) {
    _searchFlags = searchFlags;
    [self save_flags];
  }
}

- (void)save_flags {
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:self requiringSecureCoding:YES error:nil];
  [NSUserDefaults.standardUserDefaults setObject:data forKey:kMPSettingsKeyEntrySearchFilterContext];
}
@end
