// Minimal xlsx (zip) extractor using zlib: reads local file headers sequentially.
#import <Foundation/Foundation.h>
#import <zlib.h>

static NSDictionary<NSData *, NSString *> *extractZip(NSData *zip) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    const char *b = zip.bytes; NSUInteger n = zip.length;
    NSUInteger i = 0;
    while (i + 4 <= n) {
        uint32_t sig; memcpy(&sig, b + i, 4);
        if (sig != 0x04034b50) { // local file header
            // skip to next possible signature (search forward)
            const char *pat = (const char *)&sig;
            // search PK\x03\x04
            NSUInteger j = i + 1; BOOL found = NO;
            while (j + 4 <= n) { if (memcmp(b + j, "PK\x03\x04", 4) == 0) { i = j; found = YES; break; } j++; }
            if (!found) break;
            continue;
        }
        uint16_t method, nameLen, extraLen;
        uint32_t compSize;
        memcpy(&method, b + i + 8, 2);
        memcpy(&compSize, b + i + 18, 4);
        memcpy(&nameLen, b + i + 26, 2);
        memcpy(&extraLen, b + i + 28, 2);
        if (compSize == 0xFFFFFFFF) break; // data descriptor case, bail
        NSString *name = [[NSString alloc] initWithBytes:b + i + 30 length:nameLen encoding:NSUTF8StringEncoding];
        NSUInteger dataStart = i + 30 + nameLen + extraLen;
        if (dataStart + compSize > n) break;
        NSData *raw = [zip subdataWithRange:NSMakeRange(dataStart, compSize)];
        if (method == 0) {
            out[name] = raw;
        } else if (method == 8) {
            z_stream zs = {0};
            inflateInit2(&zs, -15);
            NSMutableData *dst = [NSMutableData dataWithLength:compSize * 20 + 4096];
            zs.next_in = (Bytef *)raw.bytes; zs.avail_in = (uInt)raw.length;
            zs.next_out = (Bytef *)dst.mutableBytes; zs.avail_out = (uInt)dst.length;
            int r = inflate(&zs, Z_FINISH);
            dst.length = dst.length - zs.avail_out;
            inflateEnd(&zs);
            if (r == Z_OK || r == Z_STREAM_END) out[name] = dst;
        }
        i = dataStart + compSize;
    }
    return out;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSData *zip = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];
        NSDictionary *files = extractZip(zip);
        NSData *sheet = files[@"xl/worksheets/sheet1.xml"];
        if (!sheet) { printf("no sheet1\n"); return 1; }
        NSString *xml = [[NSString alloc] initWithData:sheet encoding:NSUTF8StringEncoding];
        // xlsx inline strings: <is><t>text</t></is>  or  <v>value</v>; cells <c r="A1" t="inlineStr">
        // Extract row by row: <row ...>...</row>
        NSMutableString *out = [NSMutableString string];
        NSRange rowRange = NSMakeRange(0, xml.length);
        while (YES) {
            NSRange rowStart = [xml rangeOfString:@"<row" options:0 range:rowRange];
            if (rowStart.location == NSNotFound) break;
            NSRange rowEnd = [xml rangeOfString:@"</row>" options:0 range:NSMakeRange(rowStart.location, xml.length - rowStart.location)];
            if (rowEnd.location == NSNotFound) break;
            NSString *row = [xml substringWithRange:NSMakeRange(rowStart.location, rowEnd.location + rowEnd.length - rowStart.location)];
            // cells
            NSRange cellRange = NSMakeRange(0, row.length);
            NSMutableArray<NSString *> *cells = [NSMutableArray array];
            while (YES) {
                NSRange cs = [row rangeOfString:@"<c " options:0 range:cellRange];
                if (cs.location == NSNotFound) break;
                NSRange ce = [row rangeOfString:@"</c>" options:0 range:NSMakeRange(cs.location, row.length - cs.location)];
                if (ce.location == NSNotFound) break;
                NSString *cell = [row substringWithRange:NSMakeRange(cs.location, ce.location + ce.length - cs.location)];
                // text content: inline string <t>..</t> else <v>..</v>
                NSString *val = @"";
                NSRange t = [cell rangeOfString:@"<t>"];
                if (t.location != NSNotFound) {
                    NSRange te = [cell rangeOfString:@"</t>"];
                    val = [cell substringWithRange:NSMakeRange(t.location + t.length, te.location - t.location - t.length)];
                } else {
                    NSRange v = [cell rangeOfString:@"<v>"];
                    if (v.location != NSNotFound) {
                        NSRange ve = [cell rangeOfString:@"</v>"];
                        val = [cell substringWithRange:NSMakeRange(v.location + v.length, ve.location - v.location - v.length)];
                    }
                }
                [cells addObject:val];
                cellRange.location = ce.location + ce.length;
                cellRange.length = row.length - cellRange.location;
                if (cellRange.length <= 0) break;
            }
            [out appendString:[cells componentsJoinedByString:@" | "]];
            [out appendString:@"\n"];
            rowRange.location = rowEnd.location + rowEnd.length;
            rowRange.length = xml.length - rowRange.location;
            if (rowRange.length <= 0) break;
        }
        // XML 实体反转义（基本的）
        [out replaceOccurrencesOfString:@"&lt;" withString:@"<" options:0 range:NSMakeRange(0, out.length)];
        [out replaceOccurrencesOfString:@"&gt;" withString:@">" options:0 range:NSMakeRange(0, out.length)];
        [out replaceOccurrencesOfString:@"&quot;" withString:@"\"" options:0 range:NSMakeRange(0, out.length)];
        [out replaceOccurrencesOfString:@"&amp;" withString:@"&" options:0 range:NSMakeRange(0, out.length)];
        // 写到 stdout 太大就存文件
        NSString *path = [NSString stringWithUTF8String:argv[2]];
        [out writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
        printf("rows written to %s (%lu chars)\n", path.UTF8String, (unsigned long)out.length);
    }
    return 0;
}
