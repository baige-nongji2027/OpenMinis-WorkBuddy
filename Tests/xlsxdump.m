//
//  xlsxdump — extract an xlsx (zip) and print the first sheet as CSV-ish text.
//
#import <Foundation/Foundation.h>
#import <archive.h>
#import <archive_entry.h>

static NSString *readFile(NSString *path) {
    NSData *d = [NSData dataWithContentsOfFile:path];
    if (!d.length) return nil;
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *xlsxPath = [NSString stringWithUTF8String:argv[1]];
        NSString *outDir = [NSString stringWithUTF8String:argv[2]];
        struct archive *a = archive_read_new();
        archive_read_support_format_zip(a);
        if (archive_read_open_filename(a, xlsxPath.fileSystemRepresentation, 65536) != ARCHIVE_OK) {
            printf("open fail: %s\n", archive_error_string(a));
            return 1;
        }
        struct archive_entry *entry;
        int extracted = 0;
        while (archive_read_next_header(a, &entry) == ARCHIVE_OK) {
            NSString *name = [NSString stringWithUTF8String:archive_entry_pathname(entry)];
            NSString *dest = [outDir stringByAppendingPathComponent:name];
            NSString *dir = dest.stringByDeletingLastPathComponent;
            [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
            NSMutableData *buf = [NSMutableData data];
            const void *block; size_t size; la_int64_t off;
            while (archive_read_data_block(a, &block, &size, &off) == ARCHIVE_OK)
                [buf appendBytes:block length:size];
            [buf writeToFile:dest atomically:YES];
            extracted++;
        }
        archive_read_free(a);
        printf("extracted %d entries\n", extracted);
    }
    return 0;
}
