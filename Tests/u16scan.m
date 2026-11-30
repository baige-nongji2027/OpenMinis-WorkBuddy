// 扫描 Mach-O 里的 UTF-16LE 字串 "deepseek"
#import <Foundation/Foundation.h>
int main(int argc, char **argv) {
    NSData *d = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];
    if (!d.length) { printf("no file\n"); return 1; }
    const char *bytes = d.bytes;
    NSUInteger n = d.length;
    // UTF-16LE "deepseek" = 64 00 65 00 65 00 70 00 ...
    const char pat[] = {0x64,0x00,0x65,0x00,0x65,0x00,0x70,0x00,0x73,0x00,0x65,0x00,0x65,0x00,0x6b,0x00};
    NSUInteger found = 0;
    for (NSUInteger i = 0; i + sizeof(pat) <= n; i++) {
        if (memcmp(bytes + i, pat, sizeof(pat)) == 0) {
            // 提取前后 160 字节 UTF-16 字串
            NSUInteger start = i > 160 ? i - 160 : 0;
            printf("offset %lu: ", (unsigned long)i);
            for (NSUInteger j = start; j + 1 < n && j < i + 200; j += 2) {
                unsigned char c = (unsigned char)bytes[j], z = (unsigned char)bytes[j+1];
                if (z == 0 && c >= 0x20 && c < 0x7f) putchar(c); else break;
            }
            printf("\n");
            if (++found >= 10) break;
        }
    }
    printf("total hits: %lu\n", (unsigned long)found);
    return 0;
}
