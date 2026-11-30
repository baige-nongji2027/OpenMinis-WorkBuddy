//
//  wbprobe.m — probe WorkBuddy endpoints without a token (anonymous).
//  Expect 401 when an endpoint exists, 404 otherwise.
//
#import <Foundation/Foundation.h>

static int status(NSString *method, NSString *path, NSDictionary *headers, NSData *body) {
    NSURL *url = [NSURL URLWithString:[@"https://copilot.tencent.com" stringByAppendingString:path]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = method;
    req.timeoutInterval = 15;
    for (NSString *k in headers) [req setValue:headers[k] forHTTPHeaderField:k];
    if (body) req.HTTPBody = body;
    __block int code = 0;
    __block NSData *data = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSessionDataTask *t = [[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
            code = [(NSHTTPURLResponse *)r statusCode];
            data = d;
            dispatch_semaphore_signal(sem);
        }];
    [t resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC));
    NSString *head = data.length ? [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0, MIN((NSUInteger)300, data.length))] encoding:NSUTF8StringEncoding] : @"";
    printf("%s %s -> %d\n%s\n---\n", method.UTF8String, path.UTF8String, code, head.UTF8String ?: "(binary)");
    return code;
}

int main(void) {
    NSDictionary *jsonHeaders = @{ @"Content-Type": @"application/json", @"Accept": @"application/json", @"User-Agent": @"WorkBuddy" };
    status(@"GET",  @"/v2/models", jsonHeaders, nil);
    status(@"POST", @"/v2/billing/meter/get-user-resource-summary", jsonHeaders, [@"{}" dataUsingEncoding:NSUTF8StringEncoding]);
    status(@"GET",  @"/v2/plugin/models", jsonHeaders, nil);
    return 0;
}
