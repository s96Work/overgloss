#!/bin/bash
# Proves that the rights in the built app keep the helper off the network, and strangers off the helper: scripts/test-sandbox.sh dist/Overgloss.app
# The helper has no code that could try, so a tiny program tries instead, signed with the rights that the
# built helper has, and then with the app's. macOS only.
set -euo pipefail
app="${1:?the built app}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cat > "$work/probe.c" <<'C'
#include <arpa/inet.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

// Port 9 of this Mac, where nothing listens. The sandbox answers "not permitted", the network "refused".
int main(void) {
    struct sockaddr_in address = {.sin_family = AF_INET, .sin_port = htons(9)};
    inet_pton(AF_INET, "127.0.0.1", &address.sin_addr);
    int handle = socket(AF_INET, SOCK_STREAM, 0);
    if (handle >= 0 && connect(handle, (struct sockaddr *)&address, sizeof address) == 0) return puts("connected"), 0;
    if (errno == EPERM || errno == EACCES) return puts("blocked"), 0;
    if (errno == ECONNREFUSED) return puts("allowed"), 0;
    return puts(strerror(errno)), 0;
}
C

try() {
  local id="app.overgloss.probe.$1"
  cat > "$work/$1.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>$id</string></dict></plist>
PLIST
  codesign -d --entitlements - --xml "$2" > "$work/$1.entitlements" 2>/dev/null
  clang -o "$work/$1" "$work/probe.c" -Wl,-sectcreate,__TEXT,__info_plist,"$work/$1.plist"
  codesign --force --sign - --identifier "$id" --entitlements "$work/$1.entitlements" "$work/$1" 2>/dev/null
  "$work/$1"
}

# Another program must not reach the helper: macOS offers an app's helper to that app only.
cat > "$work/stranger.m" <<'M'
#import <Foundation/Foundation.h>
@protocol Helper
- (void)healthWithReply:(void (^)(NSData *))reply;
@end
int main(void) {
    NSXPCConnection *connection = [[NSXPCConnection alloc] initWithServiceName:@"app.overgloss.mac.helper"];
    connection.remoteObjectInterface = [NSXPCInterface interfaceWithProtocol:@protocol(Helper)];
    [connection resume];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block const char *result = "no answer";
    id<Helper> helper = [connection remoteObjectProxyWithErrorHandler:^(NSError *error) {
        result = "refused";
        dispatch_semaphore_signal(done);
    }];
    [helper healthWithReply:^(NSData *data) {
        result = "answered";
        dispatch_semaphore_signal(done);
    }];
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
    puts(result);
}
M
clang -fobjc-arc -framework Foundation -o "$work/stranger" "$work/stranger.m"
stranger="$("$work/stranger")"

helper="$(try helper "$app/Contents/XPCServices/app.overgloss.mac.helper.xpc")"
own="$(try app "$app")"
echo "SANDBOX network with the helper's rights: $helper, with the app's rights: $own"
echo "SANDBOX another program that asks the helper is: $stranger"
[ "$helper" = blocked ] && [ "$own" = allowed ] && [ "$stranger" = refused ]
