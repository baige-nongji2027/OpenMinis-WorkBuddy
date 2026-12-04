#import <Foundation/Foundation.h>

// Find the route that redeems the SMS code: the documented path answered 404,
// so this asks the server which variants exist (GET is enough to tell 404 from
// "exists but wrong method").
//
//   ./wbprobe4 <phone> <code> <state> <session_state>

static NSData *send(NSString *method, NSString *urlString, NSDictionary *body, NSInteger *statusOut) {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
    req.HTTPMethod = method;
    req.timeoutInterval = 15;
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
        out = data;
        dispatch_semaphore_signal(sem);
    }] resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC));
    return out;
}

static void tryPath(NSString *label, NSString *method, NSString *url, NSDictionary *body) {
    NSInteger st = 0;
    NSData *d = send(method, url, body, &st);
    NSString *s = d.length ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"(empty)";
    if (s.length > 600) s = [[s substringToIndex:600] stringByAppendingString:@"…"];
    printf("%-52s %-4s -> HTTP %ld  %s\n", [label UTF8String], [method UTF8String], (long)st, [s UTF8String]);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 5) { printf("usage: wbprobe4 <phone> <code> <state> <session_state>\n"); return 2; }
        NSString *phone = [NSString stringWithUTF8String:argv[1]];
        NSString *code = [NSString stringWithUTF8String:argv[2]];
        NSString *state = [NSString stringWithUTF8String:argv[3]];
        NSString *sessionState = [NSString stringWithUTF8String:argv[4]];

        NSString *base = @"https://www.workbuddy.cn/auth-v2/realms/copilot";
        NSDictionary *b1 = @{ @"phone": phone, @"sms_code": code };
        NSDictionary *b2 = @{ @"phone": phone, @"sms_code": code,
                              @"session_state": sessionState, @"state": state };

        printf("--- GET probes (404 = route absent) ---\n");
        tryPath(@"signin/oneid/login", @"GET", [base stringByAppendingString:@"/signin/oneid/login?platform=workbuddy&state=" ], nil);
        tryPath(@"signin/phone/login", @"GET", [base stringByAppendingString:@"/signin/phone/login"], nil);
        tryPath(@"signin/phone/verify", @"GET", [base stringByAppendingString:@"/signin/phone/verify"], nil);
        tryPath(@"signin/phone/sms/verify", @"GET", [base stringByAppendingString:@"/signin/phone/sms/verify"], nil);
        tryPath(@"signin/oneid/phone/login", @"GET", [base stringByAppendingString:@"/signin/oneid/phone/login"], nil);
        tryPath(@"signin/oneid/sms", @"GET", [base stringByAppendingString:@"/signin/oneid/sms"], nil);
        tryPath(@"signin/phone", @"GET", [base stringByAppendingString:@"/signin/phone"], nil);

        printf("\n--- POST probes ---\n");
        tryPath(@"signin/oneid/login  {phone,sms_code}", @"POST",
                [base stringByAppendingString:@"/signin/oneid/login"], b1);
        tryPath(@"signin/oneid/login  {+session_state,state}", @"POST",
                [base stringByAppendingString:@"/signin/oneid/login"], b2);
        tryPath(@"signin/phone/login {phone,sms_code}", @"POST",
                [base stringByAppendingString:@"/signin/phone/login"], b1);
        tryPath(@"signin/phone/verify {phone,sms_code}", @"POST",
                [base stringByAppendingString:@"/signin/phone/verify"], b1);
        tryPath(@"signin/oneid/login?state=...", @"POST",
                [NSString stringWithFormat:@"%@/signin/oneid/login?state=%@", base, state], b2);
        tryPath(@"signin/phone/sms (control, expect 200)", @"POST",
                [base stringByAppendingString:@"/signin/phone/sms"],
                @{ @"session_state": sessionState, @"state": state, @"phone": phone });
    }
    return 0;
}
