#import <Foundation/Foundation.h>
int main(void) {
    @autoreleasepool {
        __block NSData *data = nil;
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithURL:[NSURL URLWithString:@"https://models.dev/api.json"] completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
            data = d; dispatch_semaphore_signal(sem);
        }];
        [task resume];
        dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC));
        if (!data.length) { printf("no data\n"); return 1; }
        NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        NSRange r = [s rangeOfString:@"workbuddy"];
        if (r.location == NSNotFound) { printf("workbuddy not found in api.json (%lu bytes)\n", (unsigned long)data.length); return 0; }
        NSInteger start = (NSInteger)r.location - 50;
        if (start < 0) start = 0;
        NSInteger len = 3000;
        if (start + len > (NSInteger)s.length) len = (NSInteger)s.length - start;
        printf("%s\n", [s substringWithRange:NSMakeRange((NSUInteger)start, (NSUInteger)len)].UTF8String);
    }
    return 0;
}
