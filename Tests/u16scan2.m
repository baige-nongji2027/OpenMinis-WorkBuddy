#import <stdio.h>
#import <string.h>
#import <stdlib.h>
int main(int argc, char **argv) {
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror("open"); return 1; }
    fseek(f, 0, SEEK_END); long n = ftell(f); fseek(f, 0, SEEK_SET);
    char *b = malloc(n);
    if (!b || fread(b, 1, n, f) != (size_t)n) { printf("read fail\n"); return 1; }
    fclose(f);
    const char pat[] = {0x64,0x00,0x65,0x00,0x65,0x00,0x70,0x00,0x73,0x00,0x65,0x00,0x65,0x00,0x6b,0x00};
    int found = 0;
    for (long i = 0; i + (long)sizeof(pat) <= n; i++) {
        if (memcmp(b + i, pat, sizeof(pat)) == 0) {
            printf("offset %ld: ", i);
            for (long j = (i > 200 ? i - 200 : 0); j + 1 < n && j < i + 260; j += 2) {
                unsigned char c = (unsigned char)b[j], z = (unsigned char)b[j+1];
                if (z == 0 && c >= 0x20 && c < 0x7f) putchar(c); else break;
            }
            printf("\n");
            if (++found >= 12) break;
        }
    }
    printf("total: %d\n", found);
    return 0;
}
