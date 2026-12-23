/*
 * identity.h — Tasks's names, spelled once for the code and the
 * Makefile, which reads them from here.
 */
#ifndef TASKS_IDENTITY_H
#define TASKS_IDENTITY_H

/* The name shown to the user: menus, windows, the About panel. */
#define TASKS_APP_NAME "Tasks"

/* The bundle is <TASKS_BUNDLE_NAME>.app, and so is its executable. */
#define TASKS_BUNDLE_NAME "Tasks"

/* CFBundleIdentifier. */
#define TASKS_BUNDLE_ID "io.camb.hermit.tasks"

/* The folder under ~/Library/Application Support that holds the ini and the
 * attachments.  Renaming it moves none of them: move the folder by hand. */
#define TASKS_DATA_DIR_NAME "Hermit OS/tasks"

/* The app's icon in the bundle's Resources, built from
 * resources/app_icon.png by lib/make/app_icon.mk. */
#define TASKS_APP_ICON "app_icon.icns"

#endif /* TASKS_IDENTITY_H */
