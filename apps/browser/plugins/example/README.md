# Link Marker — an example Browser plugin

A plugin is a folder holding a `plugin.ini` and the files it names. This one adds a small arrow after every
link that leaves the current site, with a style sheet and a short script, on every `http` and `https` page.

Install it: copy this folder into Browser's plugins folder (Tools ▸ Open Plugins Folder), then Tools ▸ Reload
Plugins. Settings ▸ Plugins lists it and switches it on or off. See `docs/USER_GUIDE.md` in the repository for the
manifest keys and `src/plugin_api.h` for native plugins.
