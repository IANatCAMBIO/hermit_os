//
//  MPCustomFieldTableCellView.h
//  MacPass
//
//  Created by Michael Starke on 28.06.13.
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

#import <Cocoa/Cocoa.h>
#import "MPModelChangeObserving.h"

@interface MPCustomFieldTableCellView : NSTableCellView

@property (nonatomic, weak) NSTextField *labelTextField;
@property (nonatomic, weak) NSTextField *valueTextField;
@property (nonatomic, weak) NSButton *removeButton;
@property (nonatomic, weak) NSButton *protectedButton;

@property (weak) id<MPModelChangeObserving> observer;

/*
 * init_with_identifier:protectable:editable:label_placeholder:value_placeholder:
 * — a key/value row's cell view, built in code (the prototype cells of
 * MacPass's EntryInspectorView and PluginDataView interface files): the
 * key in a small caption over a row of the value field, an optional lock
 * button and a remove button. Auto Layout sizes it, so a table with
 * automatic row heights fits the row to it.
 *
 * Inputs:
 *   identifier        — the identifier the table reuses the cell by
 *   protectable       — YES: the value is a secure field with a lock
 *                       button (protectedButton) that protects it; NO: a
 *                       plain field and no lock button
 *   editable          — whether the key and value can be edited
 *   label_placeholder — the key caption's placeholder
 *   value_placeholder — the value field's placeholder
 *
 * Output: the cell view, its outlets set.
 */
- (instancetype)init_with_identifier:(NSUserInterfaceItemIdentifier)identifier
                         protectable:(BOOL)protectable
                            editable:(BOOL)editable
                   label_placeholder:(NSString *)label_placeholder
                   value_placeholder:(NSString *)value_placeholder;

@end
