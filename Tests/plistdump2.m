#import <Foundation/Foundation.h>
int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *path = [NSString stringWithUTF8String:argv[1]];
        NSDictionary *p = [NSDictionary dictionaryWithContentsOfFile:path];
        printf("keys=%lu\n", (unsigned long)p.count);
        for (NSString *k in p) printf("%s\n", k.UTF8String);
    }
    return 0;
}
