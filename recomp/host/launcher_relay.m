/* launcher_relay.m: the Multiplayer panel's Online Server rows. #included once by launcher.m, after DSRow and
 * DSLaunchView, with these defined first:
 *   RELAY_ENV(x)     the runtime's variable names (relay.c): RELAY_ENV("RELAY") is "D2_RELAY"
 *   RELAY_TITLE      the game's name in sentences
 *   RELAY_EXE        the game's executable in its folder (what the relay compares between host and joiners)
 *   RELAY_HOST_NOTE, RELAY_JOIN_NOTE  what the Room row says the player does in the game to host and to join
 *   RELAY_MAGIC      the relay's protocol word (@"D2R1", @"DFR1");  RELAY_PORT: its port when the address has none
 *   RELAY_UDP        defined for a UDP relay (Delta Force's): the room list is asked for in datagrams, not a TCP frame
 *
 * Online Server plays the game's own Internet games through a relay (runtime/win32/relay.c, recomp/relay), so nobody
 * opens a port, a firewall rule or a router mapping. No relay is built in, and the launcher holds no account, key or
 * token: someone in the group runs a relay (the game-servers repository has it, with guides for Fly.io and Edgegap)
 * and everyone pastes its address under Server.
 * A host's room is Private (only friends with its code join) or Public (listed under Find a Game for everyone who has
 * the same server and the same build of the game), and may have a password: the launcher keeps and sends only its
 * hash (SHA-256 of "room:" and the password, 16 hex digits), so neither the relay nor launcher.plist holds the
 * password itself. */
#include <CommonCrypto/CommonDigest.h>
#include <netdb.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>
#include <fcntl.h>

static NSString *const CODE_ALPHABET = @"BCDFGHJKMPQRTVWXY2346789";   /* as the relay's: no vowels, no 0/O, 1/I/L or 5/S */
enum { CODE_LEN = 6 };
static NSString *canon(NSString *c)                               /* a code as typed: any case, dashes and spaces */
{
    NSArray *parts = [c ?: @"" componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return [[[parts componentsJoinedByString:@""] uppercaseString] stringByReplacingOccurrencesOfString:@"-" withString:@""];
}
static BOOL valid_code(NSString *c)
{
    if (c.length != CODE_LEN) return NO;
    for (NSUInteger k = 0; k < c.length; k++) if ([CODE_ALPHABET rangeOfString:[c substringWithRange:NSMakeRange(k, 1)]].location == NSNotFound) return NO;
    return YES;
}
static NSString *pretty(NSString *c) { return valid_code(c) ? [NSString stringWithFormat:@"%@-%@", [c substringToIndex:3], [c substringFromIndex:3]] : c; }
static NSString *new_code(void)
{
    NSMutableString *c = [NSMutableString string];
    for (int k = 0; k < CODE_LEN; k++) [c appendString:[CODE_ALPHABET substringWithRange:NSMakeRange(arc4random_uniform((uint32_t)CODE_ALPHABET.length), 1)]];
    return c;
}

/* the rows (made by rl_rows) */
static DSRow *rlMode, *rlAddr, *rlRole, *rlCode, *rlHostCode, *rlJoinCode, *rlFind, *rlList, *rlName, *rlPass, *rlJoinPw;
static __weak NSView *rlView;
static const char *rlGameDir;

static NSString *rv(DSRow *r) { return r ? (r.choices[r.index][@"value"] ?: @"") : @""; }
static NSString *rl_trim(NSString *s) { return [s ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }
static BOOL rl_on(void) { return [rv(rlMode) isEqualToString:@"relay"]; }
static BOOL rl_join(void) { return [rv(rlRole) isEqualToString:@"join"]; }
static NSArray *one(NSString *value, NSString *label, NSString *note) { return @[@{@"value": value ?: @"", @"label": label ?: @"", @"note": note ?: @""}]; }

/* a relay's address as typed or pasted: host[:port] (a scheme, a path and spaces dropped; a bare name is that Fly.io
 * app, name.fly.dev). "" when there is none. */
static NSString *rl_address(NSString *typed)
{
    NSString *s = rl_trim(typed);
    NSRange r = [s rangeOfString:@"://"]; if (r.location != NSNotFound) s = [s substringFromIndex:NSMaxRange(r)];
    s = [s componentsSeparatedByString:@"/"].firstObject ?: @"";
    s = [[s componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@""];
    if (s.length && ![s containsString:@"."] && ![s containsString:@":"] && ![s isEqualToString:@"localhost"]) s = [s stringByAppendingString:@".fly.dev"];
    return s;
}

/* a room password's hash, as the relay compares it: the first 16 hex digits of SHA-256("room:" + password) */
static NSString *rl_hash(NSString *pw)
{
    NSData *d = [[@"room:" stringByAppendingString:pw ?: @""] dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t h[CC_SHA256_DIGEST_LENGTH]; CC_SHA256(d.bytes, (CC_LONG)d.length, h);
    NSMutableString *s = [NSMutableString string]; for (int k = 0; k < 8; k++) [s appendFormat:@"%02x", h[k]];
    return s;
}
static BOOL rl_public(void) { return [rv(rlList) isEqualToString:@"public"]; }
static NSString *rl_room_name(void) { NSString *n = rl_trim(rv(rlName)); return n.length ? n : [RELAY_TITLE stringByAppendingString:@" game"]; }

/* Find a Game: the relay's public rooms of this build, each @{code, players, max, locked, name}; nil and *err if the
 * relay can't be asked. Blocks for a few seconds at most (run off the main thread). */
static NSString *rl_build_id(void);
static NSArray<NSDictionary *> *rl_rooms_fetch(NSString *addr, NSString *build, NSString **err)
{
    NSString *host = addr, *port = RELAY_PORT; NSRange c = [addr rangeOfString:@":" options:NSBackwardsSearch];
    if (c.location != NSNotFound) { host = [addr substringToIndex:c.location]; port = [addr substringFromIndex:c.location + 1]; }
    struct addrinfo hint = {0}, *res = NULL; hint.ai_family = AF_UNSPEC;
#ifdef RELAY_UDP
    hint.ai_socktype = SOCK_DGRAM;
#else
    hint.ai_socktype = SOCK_STREAM;
#endif
    if (getaddrinfo(host.UTF8String, port.UTF8String, &hint, &res) || !res) { *err = [NSString stringWithFormat:@"Can't find the server %@.", host]; return nil; }
    int fd = socket(res->ai_family, res->ai_socktype, res->ai_protocol);
    if (fd < 0) { freeaddrinfo(res); *err = @"Can't open a connection."; return nil; }
    fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
    int rc = connect(fd, res->ai_addr, res->ai_addrlen); freeaddrinfo(res);
    struct pollfd pf = {fd, POLLOUT, 0};
    if (rc < 0 && (errno != EINPROGRESS || poll(&pf, 1, 4000) != 1 || (pf.revents & (POLLERR | POLLHUP)))) {
        close(fd); *err = [NSString stringWithFormat:@"Can't reach the server %@.", addr]; return nil; }
    NSString *text = [NSString stringWithFormat:@"%@ list %@", RELAY_MAGIC, build];
    uint8_t ans[4200]; ssize_t n = -1; NSData *body = nil; NSString *refused = nil;
    BOOL (^wait_in)(int) = ^BOOL(int ms) { struct pollfd q = {fd, POLLIN, 0}; return poll(&q, 1, ms) == 1; };
#ifdef RELAY_UDP
    uint8_t req[64] = {0}; req[0] = 9; memcpy(req + 10, text.UTF8String, MIN(strlen(text.UTF8String), sizeof req - 10));
    for (int tries = 0; tries < 3 && !body && !refused; tries++) {        /* LIST, a COOKIE back, LIST again with it, ROOMS */
        memset(req + 6, 0, 4);
        if (send(fd, req, sizeof req, 0) < 0 || !wait_in(1500) || (n = recv(fd, ans, sizeof ans, 0)) < 6) continue;
        if (ans[0] == 2 && n >= 10) { memcpy(req + 6, ans + 6, 4); if (send(fd, req, sizeof req, 0) < 0 || !wait_in(1500) || (n = recv(fd, ans, sizeof ans, 0)) < 6) continue; }
        if (ans[0] == 10) body = [NSData dataWithBytes:ans + 6 length:(NSUInteger)(n - 6)];
        else if (ans[0] == 8) refused = [[NSString alloc] initWithBytes:ans + 6 length:(NSUInteger)(n - 6) encoding:NSUTF8StringEncoding];
    }
#else
    const char *t = text.UTF8String; size_t tl = strlen(t); uint8_t req[4 + 200];
    req[0] = 1; req[1] = 0; req[2] = (uint8_t)(tl >> 8); req[3] = (uint8_t)tl; memcpy(req + 4, t, MIN(tl, (size_t)200));
    if (send(fd, req, 4 + MIN(tl, (size_t)200), 0) > 0) {
        size_t got = 0, need = 4; double until = CFAbsoluteTimeGetCurrent() + 4;
        while (got < need && got < sizeof ans && CFAbsoluteTimeGetCurrent() < until) {
            if (!wait_in(500)) continue;
            n = recv(fd, ans + got, sizeof ans - got, 0); if (n <= 0) break; got += (size_t)n;
            if (got >= 4) need = 4 + ((size_t)ans[2] << 8 | ans[3]);
        }
        if (got >= need && need >= 4) {
            if (ans[0] == 9) body = [NSData dataWithBytes:ans + 4 length:need - 4];
            else if (ans[0] == 8) refused = [[NSString alloc] initWithBytes:ans + 4 length:need - 4 encoding:NSUTF8StringEncoding];
        }
    }
#endif
    close(fd);
    if (refused) { *err = [refused hasPrefix:@"version"] ? @"That server is another kind of relay (or an older one without a room list)." : refused; return nil; }
    if (!body) { *err = [NSString stringWithFormat:@"The server %@ didn't answer.", addr]; return nil; }
    NSMutableArray *rooms = [NSMutableArray array];
    for (NSString *l in [[[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding] componentsSeparatedByString:@"\n"]) {
        NSArray *f = [l componentsSeparatedByString:@"\t"]; if (f.count < 5 || !valid_code(f[0])) continue;
        [rooms addObject:@{@"code": f[0], @"players": f[1], @"max": f[2], @"locked": @([f[3] isEqual:@"1"]), @"name": f[4]}];
    }
    return rooms;
}

/* the text rows' words, from what they hold */
static void rl_refresh(void)
{
    if (!rlAddr) return;
    NSString *addr = rl_address(rv(rlAddr));
    rlAddr.choices = one(rv(rlAddr), addr.length ? addr : @"(none)", @"The relay's address: name.fly.dev, or host:port · press to paste");
    if (!valid_code(canon(rv(rlHostCode)))) rlHostCode.choices = one(new_code(), @"", @"");
    if (!rl_join()) rlCode.choices = one(@"", pretty(canon(rv(rlHostCode))), @"Friends join with this code · press for a new one");
    else {
        NSString *j = canon(rv(rlJoinCode));
        rlCode.choices = one(@"", j.length ? pretty(j) : @"(none)", @"The host's room code · press to type it, or Find a Game");
    }
    rlFind.choices = one(@"", @"Find a Game", @"Public games on this server · press to look");
    rlName.choices = one(rv(rlName), rl_room_name(), @"What Find a Game shows · press to change it");
    rlPass.choices = one(rv(rlPass), rv(rlPass).length ? @"Password Set" : @"No Password", rv(rlPass).length ? @"Friends type it to join · press to change or clear" : @"Anyone with the code joins · press to set one");
    rlJoinPw.choices = one(rv(rlJoinPw), rv(rlJoinPw).length ? @"Password Given" : @"No Password", rv(rlJoinPw).length ? @"The room's password · press to change or clear" : @"Only for a room with one · press to type it");
    for (DSRow *r in @[rlAddr, rlCode, rlFind, rlName, rlPass, rlJoinPw]) r.index = 0;
    rlView.needsDisplay = YES;
}

/* a text entry over the window: each field @[label, value, placeholder, secret]; the values trimmed, or nil if cancelled.
 * (The launcher's Edit menu gives the boxes Cmd-V: launcher_edit_menu.) */
static NSArray<NSString *> *rl_ask(NSString *title, NSString *info, NSArray<NSArray *> *fields)
{
    NSAlert *a = [NSAlert new]; a.messageText = title; a.informativeText = info;
    CGFloat W = 340, rowH = fields.count > 1 ? 48 : 26; NSInteger n = (NSInteger)fields.count;
    NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, W, rowH * n)]; NSMutableArray<NSTextField *> *tfs = [NSMutableArray array];
    for (NSInteger k = 0; k < n; k++) {
        NSArray *f = fields[(NSUInteger)k]; CGFloat y = rowH * (n - 1 - k);
        if (n > 1) { NSTextField *l = [NSTextField labelWithString:f[0]]; l.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium]; l.frame = NSMakeRect(0, y + 27, W, 16); [box addSubview:l]; }
        NSTextField *t = [f[3] boolValue] ? [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, y, W, 24)] : [[NSTextField alloc] initWithFrame:NSMakeRect(0, y, W, 24)];
        t.stringValue = f[1] ?: @""; t.placeholderString = f[2]; [box addSubview:t]; [tfs addObject:t];
    }
    for (NSUInteger k = 0; k + 1 < tfs.count; k++) tfs[k].nextKeyView = tfs[k + 1];
    a.accessoryView = box; [a addButtonWithTitle:@"Save"]; [a addButtonWithTitle:@"Cancel"]; [a layout]; a.window.initialFirstResponder = tfs.firstObject;
    if ([a runModal] != NSAlertFirstButtonReturn) return nil;
    NSMutableArray *out = [NSMutableArray array]; for (NSTextField *t in tfs) [out addObject:rl_trim(t.stringValue)];
    return out;
}

/* the Online Server rows, in the panel's order; the ones kept in launcher.plist go in `rows` too */
static NSArray<DSRow *> *rl_rows(NSDictionary *saved, NSMutableDictionary<NSString *, DSRow *> *rows, DSRow *mode, const char *game_dir)
{
    rlMode = mode; rlGameDir = game_dir;
    BOOL (^on)(void) = ^BOOL { return rl_on(); };
    rlAddr = [DSRow new]; rlAddr.title = @"Server"; rlAddr.choices = one(saved[@"relay_addr"] ?: @"", @"", @""); rlAddr.shown = on;
    rlRole = [DSRow new]; rlRole.title = @"Room";
    rlRole.choices = @[@{@"value": @"host", @"label": @"Host a Room", @"note": RELAY_HOST_NOTE},
                       @{@"value": @"join", @"label": @"Join a Room", @"note": RELAY_JOIN_NOTE}];
    rlRole.index = [saved[@"relay_role"] isEqual:@"join"] ? 1 : 0; rlRole.shown = on;
    rlCode = [DSRow new]; rlCode.title = @"Room Code"; rlCode.choices = one(@"", @"", @""); rlCode.shown = on;
    rlHostCode = [DSRow new]; rlHostCode.choices = one(valid_code(canon(saved[@"host_code"])) ? canon(saved[@"host_code"]) : new_code(), @"", @"");
    rlJoinCode = [DSRow new]; rlJoinCode.choices = one(saved[@"join_code"] ?: @"", @"", @"");
    BOOL (^hosting)(void) = ^BOOL { return rl_on() && !rl_join(); };
    rlFind = [DSRow new]; rlFind.title = @"Find a Game"; rlFind.choices = one(@"", @"", @""); rlFind.shown = ^BOOL { return rl_on() && rl_join(); };
    rlList = [DSRow new]; rlList.title = @"Listing";
    rlList.choices = @[@{@"value": @"private", @"label": @"Private", @"note": @"Only friends you give the code to can join"},
                       @{@"value": @"public", @"label": @"Public", @"note": @"Listed under Find a Game for everyone on this server"}];
    rlList.index = [saved[@"relay_listing"] isEqual:@"public"] ? 1 : 0; rlList.shown = hosting;
    rlName = [DSRow new]; rlName.title = @"Room Name"; rlName.choices = one(saved[@"relay_name"] ?: @"", @"", @"");
    rlName.shown = ^BOOL { return rl_on() && !rl_join() && rl_public(); };
    rlPass = [DSRow new]; rlPass.title = @"Password"; rlPass.choices = one(saved[@"relay_pass"] ?: @"", @"", @""); rlPass.shown = hosting;
    rows[@"relay_role"] = rlRole; rows[@"relay_addr"] = rlAddr; rows[@"host_code"] = rlHostCode; rows[@"join_code"] = rlJoinCode;
    rlJoinPw = [DSRow new]; rlJoinPw.title = @"Password"; rlJoinPw.choices = one(saved[@"join_pass"] ?: @"", @"", @""); rlJoinPw.shown = ^BOOL { return rl_on() && rl_join(); };
    rows[@"relay_listing"] = rlList; rows[@"relay_name"] = rlName; rows[@"relay_pass"] = rlPass; rows[@"join_pass"] = rlJoinPw;   /* (passwords: their hashes only) */

    rlAddr.activate = ^{
        NSArray *got = rl_ask(@"Server Address", @"The relay everyone in the room uses, as whoever runs it gives it: name.fly.dev, or host:port (an Edgegap relay's address has its :port). Paste it with ⌘V.",
                              @[@[@"Server", rv(rlAddr), @"name.fly.dev or host:port", @NO]]);
        if (got) { rlAddr.choices = one(got[0], @"", @""); rl_refresh(); }
    };
    rlCode.activate = ^{
        if (!rl_join()) { rlHostCode.choices = one(new_code(), @"", @""); rl_refresh(); return; }
        NSArray *got = rl_ask(@"Room Code", @"The code the host gave you, like K7Q-M4P.", @[@[@"Room code", pretty(canon(rv(rlJoinCode))), @"K7Q-M4P", @NO]]);
        if (got) { rlJoinCode.choices = one(canon(got[0]), @"", @""); rl_refresh(); }
    };
    rlName.activate = ^{
        NSArray *got = rl_ask(@"Room Name", @"What everyone sees under Find a Game. Up to 32 letters.", @[@[@"Room name", rl_room_name(), [RELAY_TITLE stringByAppendingString:@" game"], @NO]]);
        if (got) { NSString *n = got[0]; if (n.length > 32) n = [n substringToIndex:32]; rlName.choices = one(n, @"", @""); rl_refresh(); }
    };
    rlPass.activate = ^{
        NSArray *got = rl_ask(@"Room Password", @"Friends type this to join your room. Leave it empty for none. Only a scrambled form of it is kept, on this Mac and at the server.",
                              @[@[@"Password", @"", rv(rlPass).length ? @"(set: type a new one, or leave empty to clear)" : @"(none)", @YES]]);
        if (got) { NSString *pw = got[0]; rlPass.choices = one(pw.length ? rl_hash(pw) : @"", @"", @""); rl_refresh(); }
    };
    rlJoinPw.activate = ^{
        NSArray *got = rl_ask(@"Room Password", @"The password the host gave you, for a room that has one. Leave it empty for none.", @[@[@"Password", @"", @"", @YES]]);
        if (got) { NSString *pw = got[0]; rlJoinPw.choices = one(pw.length ? rl_hash(pw) : @"", @"", @""); rl_refresh(); }
    };
    rlFind.activate = ^{
        NSString *addr = rl_address(rv(rlAddr));
        if (!addr.length) { NSAlert *a = [NSAlert new]; a.messageText = @"Find a Game"; a.informativeText = @"Paste the server's address first: Multiplayer, Server."; [a runModal]; return; }
        for (;;) {
            __block NSArray *rooms = nil; __block NSString *err = nil; NSString *build = rl_build_id();
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ NSString *e = nil; rooms = rl_rooms_fetch(addr, build, &e); err = e; dispatch_semaphore_signal(done); });
            while (dispatch_semaphore_wait(done, DISPATCH_TIME_NOW)) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
            NSAlert *a = [NSAlert new]; a.messageText = @"Find a Game";
            NSPopUpButton *pick = nil;
            if (!rooms) a.informativeText = err ?: @"The server didn't answer.";
            else if (!rooms.count) a.informativeText = [NSString stringWithFormat:@"No public games on %@ right now. A host chooses Listing: Public; or join with a code from a friend.", addr];
            else {
                a.informativeText = [NSString stringWithFormat:@"Public games on %@:", addr];
                pick = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 340, 26) pullsDown:NO];
                for (NSDictionary *r in rooms)
                    [pick addItemWithTitle:[NSString stringWithFormat:@"%@ · %@ of %@ players%@ · %@", r[@"name"], r[@"players"], r[@"max"], [r[@"locked"] boolValue] ? @" · password" : @"", pretty(r[@"code"])]];
                a.accessoryView = pick;
            }
            if (pick) [a addButtonWithTitle:@"Join"];
            [a addButtonWithTitle:@"Look Again"]; [a addButtonWithTitle:@"Cancel"];
            NSModalResponse r = [a runModal];
            if (pick && r == NSAlertFirstButtonReturn) {
                NSDictionary *room = rooms[(NSUInteger)pick.indexOfSelectedItem];
                NSString *hash = nil;
                if ([room[@"locked"] boolValue]) {
                    NSArray *got = rl_ask(@"Password", [NSString stringWithFormat:@"%@ has a password. The host can tell you it.", room[@"name"]], @[@[@"Password", @"", @"", @YES]]);
                    if (!got) return;
                    hash = rl_hash(got[0]);
                }
                rlJoinCode.choices = one(room[@"code"], @"", @""); rlJoinPw.choices = one(hash ?: @"", @"", @""); rl_refresh(); return;
            }
            if (r == (pick ? NSAlertSecondButtonReturn : NSAlertFirstButtonReturn)) continue;   /* Look Again */
            return;
        }
    };
    rl_refresh();
    if (getenv("DS_LAUNCHER_ROOMS")) {                             /* testing: Find a Game's list for the saved server, printed */
        NSString *e = nil; NSArray *rooms = rl_rooms_fetch(rl_address(rv(rlAddr)), rl_build_id(), &e);
        if (!rooms) printf("launcher: rooms: error: %s\n", e.UTF8String);
        for (NSDictionary *r in rooms) printf("launcher: room %s %s/%s locked=%d %s\n", [r[@"code"] UTF8String], [r[@"players"] UTF8String], [r[@"max"] UTF8String], [r[@"locked"] intValue], [r[@"name"] UTF8String]);
        printf("launcher: rooms: %lu\n", (unsigned long)rooms.count); fflush(stdout); exit(0);
    }
    return @[rlAddr, rlRole, rlFind, rlCode, rlJoinPw, rlList, rlName, rlPass];
}

/* what the relay said last time, when it went wrong (relay.c's status file in the data folder): for the window's
 * hint line, so a relay that couldn't be reached isn't only in the log */
static NSString *rl_last_error(NSString *data)
{
    NSString *t = [NSString stringWithContentsOfFile:[data stringByAppendingPathComponent:@"relay-status.txt"] encoding:NSUTF8StringEncoding error:nil];
    if (![t containsString:@"state=error"]) return nil;
    for (NSString *l in [t componentsSeparatedByString:@"\n"]) if ([l hasPrefix:@"message="]) return [l substringFromIndex:8];
    return @"something went wrong";
}

/* the Multiplayer tile's line */
static NSString *rl_summary(void)
{
    NSString *addr = rl_address(rv(rlAddr)); if (!addr.length) addr = @"no server yet";
    if (!rl_join()) return [NSString stringWithFormat:@"Online server · %@ · Host %@ room %@%@", addr, rl_public() ? @"public" : @"private", pretty(canon(rv(rlHostCode))), rv(rlPass).length ? @" · password" : @""];
    NSString *j = canon(rv(rlJoinCode));
    return [NSString stringWithFormat:@"Online server · %@ · Join %@", addr, j.length ? [@"room " stringByAppendingString:pretty(j)] : @"(no code yet)"];
}

/* Play: nil, or what is wrong with the Online Server rows */
static NSString *rl_check(void)
{
    if (!rl_on()) return nil;
    NSString *addr = rl_address(rv(rlAddr));
    if (!addr.length) return @"Paste the relay's address: Multiplayer, Server.";
    NSArray *hp = [addr componentsSeparatedByString:@":"];
    if (hp.count > 2 || (hp.count == 2 && ([hp[1] integerValue] < 1 || [hp[1] integerValue] > 65535))) return @"That address isn't one: name.fly.dev, or host:port.";
    if (!rl_join()) return nil;
    NSString *code = canon(rv(rlJoinCode));
    if (!code.length) return @"Pick a game under Find a Game, or type the host's room code: Multiplayer, Room Code.";
    if (!valid_code(code)) return [NSString stringWithFormat:@"A room code is %d letters and digits (no vowels, and no 0, 1 or 5), like K7Q-M4P.", CODE_LEN];
    return nil;
}

/* Play: the checks, then go() */
static void rl_play(NSWindow *w, void (^go)(void))
{
    (void)w;
    NSString *bad = rl_check();
    if (bad) { NSAlert *a = [NSAlert new]; a.messageText = @"Online Server"; a.informativeText = bad; [a runModal]; return; }
    go();
}

/* what the relay compares between host and joiners: the game's executable, the first 16 hex digits of its SHA-256 */
static NSString *rl_build_id(void)
{
    NSString *exe = rlGameDir ? [@(rlGameDir) stringByAppendingPathComponent:RELAY_EXE] : nil;
    NSData *d = exe ? [NSData dataWithContentsOfFile:exe options:NSDataReadingMappedIfSafe error:nil] : nil;
    if (!d) return @"unknown";
    uint8_t h[CC_SHA256_DIGEST_LENGTH]; CC_SHA256(d.bytes, (CC_LONG)d.length, h);
    NSMutableString *s = [NSMutableString string]; for (int k = 0; k < 8; k++) [s appendFormat:@"%02x", h[k]];
    return s;
}
/* Play: the runtime's relay settings (relay.c), none without Online Server; the game's process inherits them */
static void rl_env(NSString *data)
{
    static const char *const names[] = {RELAY_ENV("RELAY"), RELAY_ENV("ROOM"), RELAY_ENV("RELAY_CODE"), RELAY_ENV("RELAY_NAME"), RELAY_ENV("RELAY_BUILD"),
                                        RELAY_ENV("RELAY_STATUS"), RELAY_ENV("RELAY_PUBLIC"), RELAY_ENV("RELAY_PASS"), "CRASHLOG_PRIVATE"};
    for (size_t k = 0; k < sizeof names / sizeof *names; k++) unsetenv(names[k]);
    if (!rl_on()) return;
    NSString *relay = rl_address(rv(rlAddr));
    setenv(RELAY_ENV("RELAY"), relay.UTF8String, 1);
    if (!rl_join()) { setenv(RELAY_ENV("ROOM"), "host", 1); setenv(RELAY_ENV("RELAY_CODE"), canon(rv(rlHostCode)).UTF8String, 1); }
    else setenv(RELAY_ENV("ROOM"), canon(rv(rlJoinCode)).UTF8String, 1);
    setenv(RELAY_ENV("RELAY_NAME"), rl_room_name().UTF8String, 1);
    if (!rl_join() && rl_public()) setenv(RELAY_ENV("RELAY_PUBLIC"), "1", 1);
    NSString *pass = rl_join() ? rv(rlJoinPw) : rv(rlPass);
    if (pass.length == 16) setenv(RELAY_ENV("RELAY_PASS"), pass.UTF8String, 1);
    setenv(RELAY_ENV("RELAY_BUILD"), rl_build_id().UTF8String, 1);
    setenv(RELAY_ENV("RELAY_STATUS"), [data stringByAppendingPathComponent:@"relay-status.txt"].UTF8String, 1);
    NSMutableArray *priv = [NSMutableArray array];                 /* the crash log keeps the relay out of a report */
    if (relay.length) {
        [priv addObject:relay];
        NSString *h = [relay componentsSeparatedByString:@":"].firstObject;
        if (h.length && ![h isEqualToString:@"localhost"] && ![h hasPrefix:@"127."]) [priv addObject:h];
    }
    setenv("CRASHLOG_PRIVATE", [priv componentsJoinedByString:@"\n"].UTF8String, 1);
}
