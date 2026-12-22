#import <Cocoa/Cocoa.h>

/*
 * app_icons — shows the installed Hermit OS apps in their own icon shape.
 *
 * macOS 26 draws the icon an app ships inside a gray rounded square unless
 * the icon fills that square itself, which boxes every shaped Hermit OS
 * icon. A custom icon (the one Get Info sets) is drawn as it is, in Files,
 * in Finder and, from the app's next launch, in the Dock. So while
 * files_pref_hermit_app_icons is on (the default), every app in
 * /Applications or ~/Applications whose bundle identifier starts
 * io.camb.hermit. and has no custom icon is given its own shipped icon as
 * one. A Hermit app that already has a custom icon keeps it, so an icon
 * set by hand in Get Info stays.
 *
 * Installing or updating an app replaces its bundle and with it the custom
 * icon, so the two folders are watched (FSEvents) and an app that turns up
 * there without one gets it back within a second or so.
 *
 * Only those two folders: the bundles a build leaves in a source tree are
 * left alone, since the custom icon's Finder attribute fails
 * `codesign --verify --strict`, which a release check runs on them. The
 * installed copies still pass a plain `codesign --verify`, and satisfy
 * their designated requirement, so privacy grants survive.
 */

/*
 * files_app_icons_sync — applies files_pref_hermit_app_icons. The first
 * call starts watching the application folders and, with the preference
 * on, gives every Hermit app there its icon. A later call acts only when
 * the preference has changed since the last: turned on, the same sweep;
 * turned off, one sweep taking the custom icon off every Hermit app there
 * (after which Files leaves their icons alone). The work runs on
 * files_background_queue(); failures, such as an app the user cannot
 * write, are logged and otherwise ignored.
 *
 * Main thread only.
 */
void files_app_icons_sync(void);
