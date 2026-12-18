//
//  MPWindowAssociationsTableViewDelegate.m
//  MacPass
//
//  Created by Michael Starke on 13.02.14.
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

#import "MPWindowAssociationsTableViewDelegate.h"

#import "MPDocument.h"

#import "KeePassKit/KeePassKit.h"

/*
 * window_association_cell — a window association row's cell view, as MacPass's
 * EntryInspectorView interface file had its prototype: the window title in
 * a label as wide as the cell.
 *
 * Output: the cell view, identified "WindowAssociationCell" for reuse.
 */
static NSTableCellView *
window_association_cell(void)
{
  NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 227, 17)];
  cell.identifier = @"WindowAssociationCell";
  cell.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  NSTextField *text_field = [NSTextField labelWithString:@""];
  text_field.frame = NSMakeRect(0, 0, 226, 17);
  text_field.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
  text_field.lineBreakMode = NSLineBreakByTruncatingTail;
  [cell addSubview:text_field];
  cell.textField = text_field;
  return cell;
}

@implementation MPWindowAssociationsTableViewDelegate

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
  // update add/remove buttons?
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
  NSTableCellView *view = [tableView makeViewWithIdentifier:@"WindowAssociationCell" owner:tableView];
  if(!view) {
    view = window_association_cell();
  }
  NSString *windowTitleKeyPath = [NSString stringWithFormat:@"%@.%@",
                                  NSStringFromSelector(@selector(objectValue)),
                                  NSStringFromSelector(@selector(windowTitle))];
  
  [view.textField bind:NSValueBinding toObject:view withKeyPath:windowTitleKeyPath options:nil];
  return view;
}

@end
