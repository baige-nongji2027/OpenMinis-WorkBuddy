#import <Foundation/Foundation.h>
static NSData *send(NSString *m, NSString *u, NSDictionary *b, NSInteger *st) {
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:u]];
    r.HTTPMethod = m; r.timeoutInterval = 15;
    [r setValue:@"application/json, text/plain, */*" forHTTPHeaderField:@"Accept"];
    [r setValue:@"XMLHttpRequest" forHTTPHeaderField:@"X-Requested-With"];
    [r setValue:@"https://www.codebuddy.cn" forHTTPHeaderField:@"Origin"];
    [r setValue:@"https://www.codebuddy.cn/" forHTTPHeaderField:@"Referer"];
    [r setValue:@"WorkBuddy" forHTTPHeaderField:@"User-Agent"];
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
static void show(NSString *l, NSString *m, NSString *u, NSDictionary *b) {
    NSInteger st = 0;
    NSData *d = send(m, u, b, &st);
    NSString *s = d.length ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"(empty)";
    if (s.length > 600) s = [[s substringToIndex:600] stringByAppendingString:@"…"];
    printf("%s -> %ld\n  %s\n", [l UTF8String], (long)st, [s UTF8String]);
}
int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *ticket = [NSString stringWithUTF8String:argv[1]];
        NSString *state  = [NSString stringWithUTF8String:argv[2]];
        NSString *ss     = [NSString stringWithUTF8String:argv[3]];
        NSString *A = @"https://www.workbuddy.cn/auth-v2/realms/copilot";
        printf("== finalize (the missing step) ==\n");
        show(@"[F] GET signin/finalize", @"GET",
             [NSString stringWithFormat:@"%@/signin/finalize?ticket=%@&response_type=token&session_state=%@", A, ticket, ss], nil);
        printf("\n== token by state afterwards ==\n");
        show(@"[T] GET token?state", @"GET",
             [NSString stringWithFormat:@"https://www.workbuddy.cn/v2/plugin/auth/token?state=%@", state], nil);
    }
    return 0;
}
