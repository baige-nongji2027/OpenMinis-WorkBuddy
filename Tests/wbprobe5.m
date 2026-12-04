#import <Foundation/Foundation.h>
static NSData *send(NSString *m, NSString *u, NSDictionary *b, NSInteger *st) {
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:u]];
    r.HTTPMethod = m; r.timeoutInterval = 15;
    [r setValue:@"application/json, text/plain, */*" forHTTPHeaderField:@"Accept"];
    [r setValue:@"XMLHttpRequest" forHTTPHeaderField:@"X-Requested-With"];
    [r setValue:@"https://www.codebuddy.cn" forHTTPHeaderField:@"Origin"];
    [r setValue:@"https://www.codebuddy.cn/" forHTTPHeaderField:@"Referer"];
    [r setValue:@"WorkBuddy/5.5.6" forHTTPHeaderField:@"User-Agent"];
    if (b) { [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
             r.HTTPBody = [NSJSONSerialization dataWithJSONObject:b options:0 error:nil]; }
    if ([m isEqualToString:@"POST"]) {
        [r setValue:@"1" forHTTPHeaderField:@"X-No-Authorization"];
        [r setValue:@"1" forHTTPHeaderField:@"X-No-Enterprise-Id"];
        [r setValue:@"1" forHTTPHeaderField:@"X-No-Department-Info"];
    }
    dispatch_semaphore_t s = dispatch_semaphore_create(0);
    __block NSData *o = nil;
    [[[NSURLSession sharedSession] dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *x, NSError *e) {
        if (st) *st = ((NSHTTPURLResponse *)x).statusCode; o = d; dispatch_semaphore_signal(s);
    }] resume];
    dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC));
    return o;
}
static void show(NSString *l, NSInteger st, NSData *d) {
    NSString *s = d.length ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"(empty)";
    if (s.length > 700) s = [[s substringToIndex:700] stringByAppendingString:@"…"];
    printf("%s HTTP %ld\n%s\n", [l UTF8String], (long)st, [s UTF8String]);
}
int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *ticket = [NSString stringWithUTF8String:argv[1]];
        NSString *state  = [NSString stringWithUTF8String:argv[2]];
        NSInteger st = 0;
        // A) plugin token by state (the original step 5)
        show(@"A) GET /v2/plugin/auth/token?state=", st,
             send(@"GET", [NSString stringWithFormat:@"https://www.workbuddy.cn/v2/plugin/auth/token?state=%@", state], nil, &st));
        // B) ticket exchange candidates
        show(@"B) POST /v2/plugin/auth/token {ticket}", st,
             send(@"POST", @"https://www.workbuddy.cn/v2/plugin/auth/token", @{@"ticket": ticket}, &st));
        show(@"C) POST /v2/plugin/auth/login {ticket}", st,
             send(@"POST", @"https://www.workbuddy.cn/v2/plugin/auth/login", @{@"ticket": ticket}, &st));
        show(@"D) POST /v2/plugin/auth/ticket {ticket}", st,
             send(@"POST", @"https://www.workbuddy.cn/v2/plugin/auth/ticket", @{@"ticket": ticket}, &st));
        show(@"E) GET token?ticket=", st,
             send(@"GET", [NSString stringWithFormat:@"https://www.workbuddy.cn/v2/plugin/auth/token?ticket=%@", ticket], nil, &st));
    }
    return 0;
}
