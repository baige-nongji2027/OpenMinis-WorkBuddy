#import <Foundation/Foundation.h>
int main(void) {
    NSString *url = @"https://copilot.tencent.com/v2/plugin/auth/token?state=a8f82fd3-bd41-4f21-aa81-de7cb3b9cc56";
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = [@"{}" dataUsingEncoding:NSUTF8StringEncoding];
    __block NSData *data = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSessionDataTask *t = [[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        printf("HTTP %ld\n", (long)[(NSHTTPURLResponse *)r statusCode]);
        data = d;
        dispatch_semaphore_signal(sem);
    }];
    [t resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC));
    printf("%s\n", data.length ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].UTF8String : "(no body)");
    return 0;
}
