#import <Foundation/Foundation.h>
int main(void) {
    NSString *url = @"https://www.workbuddy.cn/login?platform=workbuddy&state=a8f82fd3-bd41-4f21-aa81-de7cb3b9cc56&version=2.0.0&loginSessionId=d9ef6e24f2a3a524047ac74409f5dfe4";
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    req.HTTPMethod = @"GET";
    __block NSInteger code = 0;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSessionDataTask *t = [[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        code = [(NSHTTPURLResponse *)r statusCode];
        NSString *loc = [(NSHTTPURLResponse *)r valueForHTTPHeaderField:@"Location"];
        printf("HTTP %ld Location=%s\n", (long)code, loc.UTF8String ?: "-");
        dispatch_semaphore_signal(sem);
    }];
    [t resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC));
    return 0;
}
