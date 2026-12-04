#import <Foundation/Foundation.h>

// Probe the WorkBuddy client-login chain (steps 1-3) without sending an SMS:
//   POST /v2/plugin/auth/state
//   GET  /auth-v2/realms/copilot/signin/oneid/login?platform=workbuddy&state=...
// Prints status, headers of interest and the JSON body of each answer, so the
// Swift client can be written against what the server really returns.

static void send(NSString *method, NSString *urlString, NSDictionary *body, void (^done)(NSData *, NSHTTPURLResponse *)) {
    NSURL *url = [NSURL URLWithString:urlString];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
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

static NSString *jsonString(NSData *d) {
    if (!d.length) return @"(empty)";
    NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    if (!s) return [NSString stringWithFormat:@"(%lu bytes binary)", (unsigned long)d.length];
    return s.length > 900 ? [[s substringToIndex:900] stringByAppendingString:@"…"] : s;
}

int main(void) {
    @autoreleasepool {
        __block NSString *state = nil;

        printf("=== 1. POST /v2/plugin/auth/state\n");
        __block NSString *authUrl = nil;
        send(@"POST", @"https://www.workbuddy.cn/v2/plugin/auth/state?platform=workbuddy",
             [NSDictionary dictionary], ^(NSData *data, NSHTTPURLResponse *r) {
            printf("HTTP %ld\n%s\n", (long)r.statusCode, [jsonString(data) UTF8String]);
            NSDictionary *j = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            NSDictionary *d = j[@"data"];
            if ([d isKindOfClass:[NSDictionary class]]) {
                state = d[@"state"];
                authUrl = d[@"authUrl"];
            }
        });
        if (!state.length) { printf("no state — stop\n"); return 1; }
        printf("state=%s\n", [state UTF8String]);
        if (authUrl.length) printf("authUrl=%s\n", [authUrl UTF8String]);

        printf("\n=== 2. GET signin/oneid/login (no redirect follow)\n");
        NSString *step2 = [NSString stringWithFormat:
            @"https://www.workbuddy.cn/auth-v2/realms/copilot/signin/oneid/login?platform=workbuddy&state=%@", state];
        send(@"GET", step2, nil, ^(NSData *data, NSHTTPURLResponse *r) {
            printf("HTTP %ld\n", (long)r.statusCode);
            NSString *loc = r.allHeaderFields[@"Location"];
            if (loc) printf("Location: %s\n", [loc UTF8String]);
            printf("%s\n", [jsonString(data) UTF8String]);
        });

        printf("\n=== 2b. same GET, with redirects followed\n");
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:step2]];
        req.timeoutInterval = 20;
        [req setValue:@"application/json, text/plain, */*" forHTTPHeaderField:@"Accept"];
        [req setValue:@"WorkBuddy/5.5.6" forHTTPHeaderField:@"User-Agent"];
        [req setValue:@"https://www.codebuddy.cn/" forHTTPHeaderField:@"Referer"];
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
            printf("final URL: %s\nHTTP %ld\n", [[r.URL absoluteString] UTF8String], (long)[(NSHTTPURLResponse *)r statusCode]);
            printf("%s\n", [jsonString(data) UTF8String]);
            dispatch_semaphore_signal(sem);
        }] resume];
        dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 25 * NSEC_PER_SEC));

        printf("\n=== done (no SMS sent)\n");
    }
    return 0;
}
