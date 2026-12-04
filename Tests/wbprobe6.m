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
static void show(NSString *l, NSString *m, NSString *u, NSDictionary *b) {
    NSInteger st = 0;
    NSData *d = send(m, u, b, &st);
    NSString *s = d.length ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"(empty)";
    if (s.length > 500) s = [[s substringToIndex:500] stringByAppendingString:@"…"];
    printf("%-46s -> %ld %s\n", [l UTF8String], (long)st, [s UTF8String]);
}
int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *ticket = [NSString stringWithUTF8String:argv[1]];
        NSString *state  = [NSString stringWithUTF8String:argv[2]];
        NSString *ss     = [NSString stringWithUTF8String:argv[3]];
        NSString *B = @"https://www.workbuddy.cn";
        NSDictionary *bt = @{ @"state": state, @"ticket": ticket };
        NSDictionary *bt2 = @{ @"state": state, @"session_state": ss, @"ticket": ticket };

        printf("--- POST /v2/plugin/auth/* ---\n");
        show(@"token {state,ticket}", @"POST", [B stringByAppendingString:@"/v2/plugin/auth/token"], bt);
        show(@"token {state,ss,ticket}", @"POST", [B stringByAppendingString:@"/v2/plugin/auth/token"], bt2);
        show(@"login {state,ticket}", @"POST", [B stringByAppendingString:@"/v2/plugin/auth/login"], bt);
        show(@"bind {state,ticket}", @"POST", [B stringByAppendingString:@"/v2/plugin/auth/bind"], bt);
        show(@"state/bind {state,ticket}", @"POST", [B stringByAppendingString:@"/v2/plugin/auth/state/bind"], bt);
        show(@"complete {state,ticket}", @"POST", [B stringByAppendingString:@"/v2/plugin/auth/complete"], bt);
        show(@"ticket {state,ticket}", @"POST", [B stringByAppendingString:@"/v2/plugin/auth/ticket"], bt);

        printf("\n--- auth-v2 side ---\n");
        NSString *A = @"https://www.workbuddy.cn/auth-v2/realms/copilot";
        show(@"signin/oneid/login {state,ticket}", @"POST", [A stringByAppendingString:@"/signin/oneid/login"], bt);
        show(@"signin/phone/verify {state,ticket}", @"POST", [A stringByAppendingString:@"/signin/phone/verify"], bt);
        show(@"signin/plugin/login {state,ticket}", @"POST", [A stringByAppendingString:@"/signin/plugin/login"], bt);
        show(@"signin/phone/plugin {state,ticket}", @"POST", [A stringByAppendingString:@"/signin/phone/plugin"], bt);

        printf("\n--- GET token?state after each attempt ---\n");
        show(@"token?state", @"GET", [NSString stringWithFormat:@"%@/v2/plugin/auth/token?state=%@", B, state], nil);
    }
    return 0;
}
