#import <Foundation/Foundation.h>

// WorkBuddy client-login probe, step 4: redeem the SMS code.
//   POST /auth-v2/realms/copilot/signin/oneid/login  {phone, sms_code}
// Then step 5: GET /v2/plugin/auth/token?state=<state>
//
//   ./wbprobe3 <phone> <code> <state> <session_state>

static NSData *send(NSString *method, NSString *urlString, NSDictionary *body, NSInteger *statusOut) {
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
    __block NSData *out = nil;
    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
        if (statusOut) *statusOut = ((NSHTTPURLResponse *)r).statusCode;
        if (e) printf("   network error: %s\n", [e.localizedDescription UTF8String]);
        out = data;
        dispatch_semaphore_signal(sem);
    }] resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 25 * NSEC_PER_SEC));
    return out;
}

static void dump(NSString *label, NSData *d) {
    NSString *s = d.length ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"(empty)";
    if (s.length > 1500) s = [[s substringToIndex:1500] stringByAppendingString:@"…"];
    printf("%s: %s\n", [label UTF8String], [s UTF8String]);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 5) { printf("usage: wbprobe3 <phone> <code> <state> <session_state>\n"); return 2; }
        NSString *phone = [NSString stringWithUTF8String:argv[1]];
        NSString *code = [NSString stringWithUTF8String:argv[2]];
        NSString *state = [NSString stringWithUTF8String:argv[3]];
        NSString *sessionState = [NSString stringWithUTF8String:argv[4]];

        // 4. redeem code. Try the documented body first, then with session_state.
        NSInteger st = 0;
        printf("4a. POST signin/oneid/login {phone, sms_code}\n");
        NSData *d4 = send(@"POST", @"https://www.workbuddy.cn/auth-v2/realms/copilot/signin/oneid/login",
                          @{ @"phone": phone, @"sms_code": code }, &st);
        printf("   HTTP %ld\n", (long)st);
        dump(@"   body", d4);

        if (st < 200 || st > 299) {
            printf("4b. retry with session_state + state\n");
            d4 = send(@"POST", @"https://www.workbuddy.cn/auth-v2/realms/copilot/signin/oneid/login",
                      @{ @"phone": phone, @"sms_code": code,
                         @"session_state": sessionState, @"state": state }, &st);
            printf("   HTTP %ld\n", (long)st);
            dump(@"   body", d4);
        }

        // 5. token
        printf("\n5. GET token?state=%s\n", [state UTF8String]);
        NSString *url5 = [NSString stringWithFormat:@"https://www.workbuddy.cn/v2/plugin/auth/token?state=%@", state];
        NSInteger st5 = 0;
        NSData *d5 = send(@"GET", url5, nil, &st5);
        printf("   HTTP %ld\n", (long)st5);
        dump(@"   body", d5);

        // If pending, wait and try again a few times.
        for (int i = 0; i < 4; i++) {
            NSDictionary *j = [NSJSONSerialization JSONObjectWithData:d5 options:0 error:nil];
            NSNumber *code0 = j[@"code"];
            if (code0 && code0.intValue == 0 && j[@"data"]) break;
            printf("   …pending, retry %d\n", i + 1);
            [NSThread sleepForTimeInterval:2.0];
            d5 = send(@"GET", url5, nil, &st5);
            dump(@"   body", d5);
        }
    }
    return 0;
}
