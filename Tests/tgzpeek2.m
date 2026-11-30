#import <Foundation/Foundation.h>
#import <zlib.h>
int main(int argc, char **argv) {
    @autoreleasepool {
        NSData *gz = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];
        NSString *want = [NSString stringWithUTF8String:argv[2]];
        z_stream zs = {0};
        inflateInit2(&zs, 16 + MAX_WBITS);
        NSMutableData *tar = [NSMutableData dataWithLength:16 * 1024 * 1024];
        zs.next_in = (Bytef *)gz.bytes; zs.avail_in = (uInt)gz.length;
        zs.next_out = (Bytef *)tar.mutableBytes; zs.avail_out = (uInt)tar.length;
        inflate(&zs, Z_FINISH);
        tar.length = tar.length - zs.avail_out;
        inflateEnd(&zs);
        const char *b = tar.bytes; NSUInteger n = tar.length, i = 0;
        while (i + 512 <= n) {
            const char *h = b + i;
            if (h[0] == 0) break;
            char name[256] = {0};
            memcpy(name, h, 100);
            char sizeStr[13] = {0};
            memcpy(sizeStr, h + 124, 12);
            unsigned long size = strtoul(sizeStr, NULL, 8);
            NSString *nm = [NSString stringWithUTF8String:name];
            if ([nm hasSuffix:want]) {
                NSData *d = [tar subdataWithRange:NSMakeRange(i + 512, size)];
                printf("%s\n%s\n", nm.UTF8String, [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding].UTF8String);
                return 0;
            }
            unsigned long blocks = (size + 511) / 512;
            i += 512 + blocks * 512;
        }
        printf("not found: %s\n", want.UTF8String);
    }
    return 0;
}
