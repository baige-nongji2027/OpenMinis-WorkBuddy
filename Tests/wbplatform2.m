#import <Foundation/Foundation.h>
static NSData *fetchSync(NSURLRequest *req) {
    __block NSData *data = nil;
    __block NSError *err = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSession *s = [NSURLSession sessionWithConfiguration:[NSURLSessionConfiguration defaultSessionConfiguration]];
    [[s dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        data = d; err = e;
        dispatch_semaphore_signal(sem);
    }] resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC));
    if (err) printf("transport error: %s\n", err.localizedDescription.UTF8String);
    return data;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *platform = [NSString stringWithUTF8String:argv[1]];
        NSString *url = [NSString stringWithFormat:@"https://copilot.tencent.com/v2/plugin/auth/state?platform=%@", platform];
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
        req.HTTPMethod = @"POST";
        [req setValue:@"1" forHTTPHeaderField:@"X-No-Authorization"];
        [req setValue:@"1" forHTTPHeaderField:@"X-No-Enterprise-Id"];
        [req setValue:@"1" forHTTPHeaderField:@"X-No-Department-Info"];
        [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        [req setValue:@"XMLHttpRequest" forHTTPHeaderField:@"X-Requested-With"];
        [req setValue:@"https://www.codebuddy.cn" forHTTPHeaderField:@"Origin"];
        [req setValue:@"https://www.codebuddy.cn/" forHTTPHeaderField:@"Referer"];
        [req setValue:@"CLI/2.63.2 CodeBuddy/2.63.2" forHTTPHeaderField:@"User-Agent"];
        req.HTTPBody = [@"{}" dataUsingEncoding:NSUTF8StringEncoding];
        NSData *d = fetchSync(req);
        printf("platform=%s -> %s\n", platform.UTF8String, d.length ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding].UTF8String : "(none)");
    }
    return 0;
}
