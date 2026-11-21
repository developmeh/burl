/* Compiles each line of stdin as a regular expression with ICU4C, the
 * engine under Android's java.util.regex, and fails when ICU refuses one
 * (plan 1507, DROID-SCREENS, S24 run 1 defect D3: a pattern the JVM
 * accepted crashed the phone). The lines come from test/PatternsList.kt.
 *
 * Exit 0 when every pattern compiles, 1 when any is refused, 2 when there
 * is nothing to check, so an empty list cannot pass as a clean one. */
#include <stdio.h>
#include <string.h>
#include <unicode/uregex.h>
#include <unicode/ustring.h>

int main(void) {
    char line[4096];
    int checked = 0, refused = 0;
    while (fgets(line, sizeof line, stdin)) {
        size_t n = strlen(line);
        if (n && line[n - 1] == '\n') line[--n] = '\0';
        if (!n) continue;
        UErrorCode status = U_ZERO_ERROR;
        UParseError where;
        UChar pattern[4096];
        int32_t length = 0;
        u_strFromUTF8(pattern, 4096, &length, line, (int32_t)n, &status);
        URegularExpression *re = U_SUCCESS(status) ? uregex_open(pattern, length, 0, &where, &status) : NULL;
        checked++;
        if (U_FAILURE(status)) {
            refused++;
            printf("ICU refuses %s: %s at offset %d\n", line, u_errorName(status), where.offset);
        } else {
            printf("ICU compiles %s\n", line);
        }
        if (re) uregex_close(re);
    }
    if (!checked) {
        printf("no patterns to check\n");
        return 2;
    }
    printf("%d pattern(s), %d refused by ICU\n", checked, refused);
    return refused ? 1 : 0;
}
