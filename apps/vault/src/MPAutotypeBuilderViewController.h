//
//  MPAutotypeBuilderViewController.h
//  MacPass
//
//  Created by Michael Starke on 01/09/16.
//  Copyright © 2016 HicknHack Software GmbH. All rights reserved.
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

#import <Cocoa/Cocoa.h>

@interface MPAutotypeBuilderViewController : NSViewController

/*
 * sequenceField — the bound text field the sequence is built for: the
 * builder starts from its sequence, and Set Autotype Sequence writes the
 * built one back through its value binding.
 */
@property (weak) NSTextField *sequenceField;

/*
 * setAutotypeSequence: — put the built sequence in sequenceField and close
 * the builder.
 *
 * Inputs:
 *   sender — the Set Autotype Sequence button
 *
 * Output: none
 */
- (IBAction)setAutotypeSequence:(id)sender;

@end
