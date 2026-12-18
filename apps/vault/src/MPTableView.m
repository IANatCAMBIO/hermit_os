//
//  MPTableView.m
//  MacPass
//
//  Created by Michael Starke on 07.06.13.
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

#import "MPTableView.h"
#import "MPNotifications.h"
#import "shared_ui.h"

@interface MPTableView () {
  BOOL _didBecomeFirstResponder;
}

@end

@implementation MPTableView

/*
 * mouseDown: — select the clicked entry on the mouse-down
 * (shared_ui_select_on_mouse_down), then let NSTableView track the click;
 * when the click made the table first responder, tell the window's
 * controllers (MPDidActivateViewNotification).
 *
 * Inputs:
 *   theEvent — the mouse-down event
 *
 * Output: none.
 */
- (void)mouseDown:(NSEvent *)theEvent {
  shared_ui_select_on_mouse_down(self, theEvent);
  [super mouseDown:theEvent];
  if(_didBecomeFirstResponder) {
    [[NSNotificationCenter defaultCenter] postNotificationName:MPDidActivateViewNotification
                                                        object:self
                                                      userInfo:nil];
  }
  _didBecomeFirstResponder = NO;
}

- (BOOL)becomeFirstResponder {
  _didBecomeFirstResponder = YES;
  return YES;
}

@end
