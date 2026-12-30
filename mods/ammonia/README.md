Ammonia is a modern macOS extension/tweak loader, enabling modifications on Mac systems. SIP must be disabled. 

# Installing

Build this fork; upstream's package lacks its fixes ([docs/RELEASE_NOTES.md](docs/RELEASE_NOTES.md)).

Prerequisites: Xcode Command Line Tools and CMake 3.15 or later
(`sudo port install cmake`, or `brew install cmake`).

1. Turn off SIP: `csrutil disable` in Recovery ([step by step](../../docs/DISABLING_SIP.md)).
2. `sh setup_frida.sh && sh compile.sh && sh package.sh` makes `ammonia.pkg`.
   `setup_frida.sh` downloads frida-gum and stops if a checksum is wrong.
3. Open `ammonia.pkg`. It also turns library validation off for the whole
   system and adds `-arm64e_preview_abi` to the boot arguments.
4. Restart.

Only the apps named in `/private/var/ammonia/core/ammonia.allowlist` get
tweaks. The package puts this folder's `ammonia.allowlist` there unless there
is one already ([docs/WHITELISTS.md](docs/WHITELISTS.md)). To upgrade an
installation, use `sudo sh install.sh`.

The Makefile has the same steps as goals: `make`, `make package`,
`make install` (the upgrade), `make install-allowlist` (replaces the installed
list with this folder's) and `make uninstall`.

# Uninstalling

`sudo sh uninstaller.sh` asks first, undoes the package's two system settings
and removes the files during the next restart. It asks before restarting.


# Developing Tweaks for Ammonia

Ammonia simply loads dynamic libraries at runtime. This allows developers to write and inject functionality directly into the runtime environment with minimal setup.

You must compile for both `arm64` & `arm64e` architectures. (And optionally x86_64 if Rosetta support is desired)

## Example (using clang or Makefile):

clang -arch arm64 -arch arm64e -dynamiclib -o YourTweak.dylib YourTweak.m

## Entry Points

Ammonia will automatically invoke your entrypoint function when the tweak is loaded. You can use any of the following styles:

### 1. Objective-C +load

If you’re writing Objective-C code:
```objc
@implementation YourTweak
+ (void)load {
    NSLog(@"[!] YourTweak loaded!");
    // Your initialization logic here
}
@end
```
### 2. C Constructor

For plain C/C++ tweaks, mark a function with `__attribute__((constructor))`:
```c
__attribute__((constructor))
static void init_tweak(void) {
    printf("[!] Tweak constructor called!\n");
    // Initialization code here
}
```
### 3. Ammonia-Specific Entry Function

Ammonia can also call a function named `void LoadFunction(void *gum_interceptor);`. This is called directly after your tweak gets loaded into runtime.

This acts similarly to a main() for your tweak. Make sure this symbol is exported.

Example:
```c
void LoadFunction(void *gum_interceptor) {
    printf("[!] LoadFunction called with gum interceptor %p\n", gum_interceptor);
}
```

## Support Ammonia
[![Ko-fi](https://img.shields.io/badge/Ko--fi-F16061?style=for-the-badge&logo=ko-fi&logoColor=white)](https://ko-fi.com/corebedtime)
