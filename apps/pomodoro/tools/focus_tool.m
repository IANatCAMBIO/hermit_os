/*
 * focus_tool.m — switches Do Not Disturb from the command line, with the
 * code the app uses: for checking Control Center's identifiers after a macOS
 * update.  The terminal it runs in needs the Accessibility permission.
 *
 * Usage: focus_tool on|off
 */
#import "focus.h"

#include <stdio.h>
#include <string.h>

/*
 * main — switch it and say what happened.
 *
 * Output:
 *   0 on success, 1 on failure, 2 on bad usage.
 */
int
main(int argc, char **argv)
{
    if (argc != 2 || (strcmp(argv[1], "on") != 0 && strcmp(argv[1], "off") != 0)) {
        fprintf(stderr, "usage: %s on|off\n", argv[0]);
        return 2;
    }
    @autoreleasepool {
        BOOL changed = NO;
        NSString *problem = focus_switch(strcmp(argv[1], "on") == 0, &changed);

        if (problem != nil) {
            fprintf(stderr, "%s\n", problem.UTF8String);
            return 1;
        }
        printf("Do Not Disturb is %s%s\n", argv[1], changed ? "" : ", as it was");
    }
    return 0;
}
