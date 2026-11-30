#import <Foundation/Foundation.h>
int main(void) {
    @autoreleasepool {
        NSString *url = @"https://copilot.tencent.com/v2/plugin/auth/state?platform=workbuddy";
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
        req.HTTPMethod = @"POST";
        [req setValue:@"1" forHTTPHeaderField:@"X-No-Authorization"];
        [req setValue:@"1" forHTTPHeaderField:@"X-No-Enterprise-Id"];
        [req setValue:@"1" forHTTPHeaderField:@"X-No-Department-Info"];
        [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        [req setValue:@"application/json, text/plain, */*" forHTTPHeaderField:@"Accept"];
        [req setValue:@"XMLHttpRequest" forHTTPHeaderField:@"X-Requested-With"];
        [req setValue:@"https://www.codebuddy.cn" forHTTPHeaderField:@"Origin"];
        [req setValue:@"https://www.codebuddy.cn/" forHTTPHeaderField:@"Referer"];
        [req setValue:@"CLI/2.63.2 CodeBuddy/2.63.2" forHTTPHeaderField:@"User-Agent"];
        req.HTTPBody = [@"{}" dataUsingEncoding:NSUTF8StringEncoding];
        __block NSData *data = nil; __block NSInteger code = 0;
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
            code = [(NSHTTPURLResponse *)r statusCode]; data = d; dispatch_semaphore_signal(sem);
        }];
        [task resume];
        dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC));
        printf("HTTP %ld: %s\n", (long)code, data.length ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].UTF8String : "(empty)");
    }
    return 0;
}
