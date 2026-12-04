#import <Foundation/Foundation.h>

// WorkBuddy client-login probe, steps 1-3:
//   POST /v2/plugin/auth/state?platform=workbuddy      -> state
//   GET  /auth-v2/realms/copilot/signin/oneid/login    -> session_state
//   POST /auth-v2/realms/copilot/signin/phone/sms      -> sends the code
// Prints every answer verbatim; sends no verification code itself.
//
//   ./wbprobe2 <phone>

static void send(NSString *method, NSString *urlString, NSDictionary *body, void (^done)(NSData *, NSHTTPURLResponse *)) {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
    req.HTTPMethod = method;
    req.timeoutInterval = 20;
    [req setValue:@"application/json, text/plain, */*" forHTTPHeaderField:@"Accept"];
    [req setValue:@"XMLHttpRequest" forHTTPHeaderField:@"X-Requested-With"];
    [req setValue:@"https://www.codebuddy.cn" forHTTPHeaderField:@"Origin"];
    [req setValue:@"https://www.codebuddy.cn/" forHTTPHeaderField:@"Referer"];
    [req setValue:@"WorkBuddy/5.5.6" forHTTPHeaderField:@"User-Agent"];
    if (body) {
        [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        req.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    }
    if ([method isEqualToString:@"POST"]) {
        [req setValue:@"1" forHTTPHeaderField:@"X-No-Authorization"];
        [req setValue:@"1" forHTTPHeaderField:@"X-No-Enterprise-Id"];
        [req setValue:@"1" forHTTPHeaderField:@"X-No-Department-Info"];
    }
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
        done(data, (NSHTTPURLResponse *)r);
        dispatch_semaphore_signal(sem);
    }] resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 25 * NSEC_PER_SEC));
}

static NSData *sendSync(NSString *method, NSString *urlString, NSDictionary *body, NSInteger *statusOut) {
    __block NSData *out = nil;
    send(method, urlString, body, ^(NSData *data, NSHTTPURLResponse *r) {
        if (statusOut) *statusOut = r.statusCode;
        out = data;
    });
    return out;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2) { printf("usage: wbprobe2 <phone>\n"); return 2; }
        NSString *phone = [NSString stringWithUTF8String:argv[1]];

        // 1. state
        NSInteger st = 0;
        NSData *d1 = sendSync(@"POST", @"https://www.workbuddy.cn/v2/plugin/auth/state?platform=workbuddy",
                              [NSDictionary dictionary], &st);
        NSDictionary *j1 = [NSJSONSerialization JSONObjectWithData:d1 options:0 error:nil];
        NSString *state = j1[@"data"][@"state"];
        printf("1. state  HTTP %ld  state=%s\n", (long)st, [state ?: @"(none)" UTF8String]);
        if (!state.length) { printf("no state, stop\n"); return 1; }

        // 2. session_state
        NSString *url2 = [NSString stringWithFormat:
            @"https://www.workbuddy.cn/auth-v2/realms/copilot/signin/oneid/login?platform=workbuddy&state=%@", state];
        NSData *d2 = sendSync(@"GET", url2, nil, &st);
        NSDictionary *j2 = [NSJSONSerialization JSONObjectWithData:d2 options:0 error:nil];
        NSString *sessionState = j2[@"session_state"];
        printf("2. session HTTP %ld  session_state=%s\n", (long)st, [sessionState ?: @"(none)" UTF8String]);
        if (!sessionState.length) {
            printf("body: %s\n", [[[NSString alloc] initWithData:d2 encoding:NSUTF8StringEncoding] UTF8String]);
            return 1;
        }

        // 3. SMS
        NSDictionary *body3 = @{ @"session_state": sessionState, @"state": state, @"phone": phone };
        NSData *d3 = sendSync(@"POST", @"https://www.workbuddy.cn/auth-v2/realms/copilot/signin/phone/sms", body3, &st);
        printf("3. sms    HTTP %ld\n%s\n", (long)st,
               [[[NSString alloc] initWithData:d3 encoding:NSUTF8StringEncoding] UTF8String]);

        printf("\n-- carried forward for step 4 --\nstate=%s\nsession_state=%s\n",
               [state UTF8String], [sessionState UTF8String]);
    }
    return 0;
}
