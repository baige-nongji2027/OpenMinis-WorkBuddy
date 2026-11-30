// 解 gzip + 解 tar，列出文件并打印 package.json
#import <Foundation/Foundation.h>
#import <zlib.h>
int main(int argc, char **argv) {
    @autoreleasepool {
        NSData *gz = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];
        z_stream zs = {0};
        inflateInit2(&zs, 16 + MAX_WBITS); // gzip
        NSMutableData *tar = [NSMutableData dataWithLength:8 * 1024 * 1024];
        zs.next_in = (Bytef *)gz.bytes; zs.avail_in = (uInt)gz.length;
        zs.next_out = (Bytef *)tar.mutableBytes; zs.avail_out = (uInt)tar.length;
        int r = inflate(&zs, Z_FINISH);
        tar.length = tar.length - zs.avail_out;
        inflateEnd(&zs);
        if (r != Z_STREAM_END) { printf("gunzip fail %d\n", r); return 1; }
        // tar: 512-byte headers; name at 0 (100 bytes), size at 124 (12 bytes octal)
        const char *b = tar.bytes; NSUInteger n = tar.length, i = 0;
        while (i + 512 <= n) {
            const char *h = b + i;
            if (h[0] == 0) break;
            char name[101] = {0};
            memcpy(name, h, 100);
            char sizeStr[13] = {0};
            memcpy(sizeStr, h + 124, 12);
            unsigned long size = strtoul(sizeStr, NULL, 8);
            NSString *nm = [NSString stringWithUTF8String:name];
            printf("%s (%lu bytes)\n", nm.UTF8String, size);
            if ([nm hasSuffix:@"package.json"]) {
                NSData *pj = [tar subdataWithRange:NSMakeRange(i + 512, MIN((NSUInteger)size, 4000))];
                printf("--- package.json ---\n%s\n--------------------\n", pj.bytes);
            }
            unsigned long blocks = (size + 511) / 512;
            i += 512 + blocks * 512;
        }
    }
    return 0;
}
