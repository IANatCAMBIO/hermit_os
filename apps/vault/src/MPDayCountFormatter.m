//
//  MPDayCountFormatter.m
//  MacPass
//
//  Created by Michael Starke on 15.10.17.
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

#import "MPDayCountFormatter.h"

@implementation MPDayCountFormatter

- (instancetype)init  {
  self = [super init];
  if(self) {
    [self _setupDefaults];
  }
  return self;
}

- (void)_setupDefaults {
  self.valueFormat = NSLocalizedString(@"%ld_DAYS", @"Display format for days. Should contain a long decimal placeholder!");
}

/*
 * stringForObjectValue: — the day count as text, in valueFormat.
 *
 * Inputs:
 *   obj — the field's value: an NSNumber of days, or anything else while
 *         the field is being built (an empty string) or unbound
 *
 * Output: the formatted text, or an empty string when obj is not a
 * number (NSFormatter allows nil, but an NSTextField given nil raises).
 */
- (NSString *)stringForObjectValue:(id)obj {
  if(![obj isKindOfClass:NSNumber.class]) {
    return @"";
  }
  NSNumber *number = obj;
  return [NSString stringWithFormat:self.valueFormat, number.integerValue];
}

- (BOOL)getObjectValue:(out id  _Nullable __autoreleasing *)obj forString:(NSString *)string errorDescription:(out NSString *__autoreleasing  _Nullable *)error {
  NSAssert(NO,@"Value from string extraction not supported!");
  return NO;
}

@end
