#import <Foundation/Foundation.h>
int main(int argc, char **argv) {
    NSString *path = [NSString stringWithUTF8String:argv[1]];
    NSDictionary *p = [NSDictionary dictionaryWithContentsOfFile:path];
    for (NSString *k in p) {
        id v = p[k];
        NSString *s = [v isKindOfClass:[NSArray class]] || [v isKindOfClass:[NSDictionary class]]
            ? [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:v options:0 error:nil] encoding:NSUTF8StringEncoding]
            : [v description];
        printf("%s = %s\n", k.UTF8String, s.UTF8String ?: "");
    }
    return 0;
}
