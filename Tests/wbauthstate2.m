//
//  wbauthstate2 — fetch auth/state and print the exact authUrl the server
//  hands back, so we know whether version/loginSessionId are in it.
//
#import <Foundation/Foundation.h>
int main(void) {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://copilot.tencent.com/v2/plugin/auth/state?platform=workbuddy"]];
    req.HTTPMethod = @"POST";
    [req setValue:@"1" forHTTPHeaderField:@"X-No-Authorization"];
    [req setValue:@"1" forHTTPHeaderField:@"X-No-Enterprise-Id"];
    [req setValue:@"1" forHTTPHeaderField:@"X-No-Department-Info"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = [@"{}" dataUsingEncoding:NSUTF8StringEncoding];
    __block NSData *data = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSessionDataTask *t = [[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        printf("HTTP %ld\n", (long)[(NSHTTPURLResponse *)r statusCode]);
        data = d; dispatch_semaphore_signal(sem);
    }];
    [t resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC));
    printf("%s\n", data.length ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].UTF8String : "(no body)");
    return 0;
}
