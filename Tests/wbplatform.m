// Probe which platform= values auth/state accepts (response shape differences).
#import <Foundation/Foundation.h>
static void probe(NSString *platform) {
    NSString *url = [NSString stringWithFormat:@"https://copilot.tencent.com/v2/plugin/auth/state?platform=%@", platform];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    req.HTTPMethod = @"POST";
    [req setValue:@"1" forHTTPHeaderField:@"X-No-Authorization"];
    [req setValue:@"1" forHTTPHeaderField:@"X-No-Enterprise-Id"];
    [req setValue:@"1" forHTTPHeaderField:@"X-No-Department-Info"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    // CLI headers exactly as the device flow sends
    [req setValue:@"application/json, text/plain, */*" forHTTPHeaderField:@"Accept"];
    [req setValue:@"XMLHttpRequest" forHTTPHeaderField:@"X-Requested-With"];
    [req setValue:@"https://www.codebuddy.cn" forHTTPHeaderField:@"Origin"];
    [req setValue:@"https://www.codebuddy.cn/" forHTTPHeaderField:@"Referer"];
    [req setValue:@"CLI/2.63.2 CodeBuddy/2.63.2" forHTTPHeaderField:@"User-Agent"];
    req.HTTPBody = [@"{}" dataUsingEncoding:NSUTF8StringEncoding];
    __block NSData *data = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSessionDataTask *t = [[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        printf("platform=%s HTTP %ld\n", platform.UTF8String, (long)[(NSHTTPURLResponse *)r statusCode]);
        data = d;
        dispatch_semaphore_signal(sem);
    }];
    [t resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC));
    printf("%s\n---\n", data.length ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].UTF8String : "(no body)");
}
int main(void) {
    @autoreleasepool {
        probe(@"workbuddy");
        probe(@"CLI");
        probe(@"ide");
    }
    return 0;
}
