#import <Foundation/Foundation.h>
int main(void) {
    @autoreleasepool {
        __block NSData *data = nil;
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithURL:[NSURL URLWithString:@"https://models.dev/api.json"] completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
            data = d; dispatch_semaphore_signal(sem);
        }];
        [task resume];
        // resume below
        dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC));
        if (!data.length) { printf("no data\n"); return 1; }
        id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![json isKindOfClass:[NSDictionary class]]) { printf("bad json\n"); return 1; }
        NSDictionary *wb = json[@"workbuddy"] ?: json[@"workBuddy"];
        if (!wb) { printf("no workbuddy key. keys sample:\n"); int i=0; for (NSString *k in json) { printf("  %s\n", k.UTF8String); if (++i>40) break; } return 0; }
        NSDictionary *models = wb[@"models"] ?: @{};
        printf("workbuddy models (%lu):\n", (unsigned long)models.count);
        for (NSString *id in models) {
            NSDictionary *m = models[id];
            printf("  %s (%s)\n", id.UTF8String, [m[@"name"] ?: @"" UTF8String]);
        }
    }
    return 0;
}
