#import <Foundation/Foundation.h>
int main(void) {
    @autoreleasepool {
        __block NSData *d = nil; __block NSInteger code = 0;
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        NSURLSessionDataTask *t = [[NSURLSession sharedSession] dataTaskWithURL:[NSURL URLWithString:@"https://api.github.com/repos/baige-nongji2027/OpenMinis-WorkBuddy/actions/runs?per_page=3"] completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
            code = [(NSHTTPURLResponse *)r statusCode]; d = data;
            dispatch_semaphore_signal(sem);
        }];
        [t resume];
        dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 25 * NSEC_PER_SEC));
        if (!d.length) { printf("no response\n"); return 1; }
        printf("HTTP %ld\n", (long)code);
        id json = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
        for (NSDictionary *run in json[@"workflow_runs"]) {
            printf("%s | %s | %s\n",
                [run[@"name"] ?: @"" UTF8String],
                [run[@"status"] ?: @"" UTF8String],
                [run[@"conclusion"] ?: @"-" UTF8String]);
        }
    }
    return 0;
}
