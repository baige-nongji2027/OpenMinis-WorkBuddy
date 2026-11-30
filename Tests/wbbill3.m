#import <Foundation/Foundation.h>
int main(void) {
    NSURL *url = [NSURL URLWithString:@"https://copilot.tencent.com/billing/meter/get-user-resource-summary"];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = [@"{}" dataUsingEncoding:NSUTF8StringEncoding];
    __block NSData *data = nil; __block NSInteger code = 0;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        code = [(NSHTTPURLResponse *)r statusCode]; data = d; dispatch_semaphore_signal(sem);
    }];
    [task resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC));
    printf("HTTP %ld\n%s\n", (long)code, data.length ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].UTF8String : "(none)");
    return 0;
}
