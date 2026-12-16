/* plymouth-parse.c - run Plymouth's own script parser on a .script file.
 *
 * Plymouth ships no command that only parses a theme script (plymouthd parses it
 * when it loads the theme on a real display), so tests/bats/branding.bats builds
 * this from a Plymouth source tree when PLYMOUTH_SRC points at one:
 * script-parse.c, script-scan.c and what they need. Exit 0 = parsed.
 */
#include <stdio.h>
#include "script-parse.h"

int main(int argc, char **argv)
{
        if (argc != 2) {
                fprintf(stderr, "usage: plymouth-parse FILE.script\n");
                return 2;
        }
        if (!script_parse_file(argv[1])) {
                fprintf(stderr, "plymouth-parse: %s does not parse\n", argv[1]);
                return 1;
        }
        printf("parsed ok\n");
        return 0;
}
