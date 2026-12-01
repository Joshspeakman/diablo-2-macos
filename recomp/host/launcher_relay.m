/* launcher_relay.m: the Multiplayer panel's Online Server rows. #included once by launcher.m, after DSRow and
 * DSLaunchView, with these defined first:
 *   RELAY_ENV(x)     the runtime's variable names (relay.c): RELAY_ENV("RELAY") is "D2_RELAY"
 *   RELAY_GAME       the game's name at a lobby;  RELAY_APP: the Edgegap app a relay is registered as
 *   RELAY_TITLE      the game's name in sentences;  RELAY_HOME: the folder in Application Support for the secrets
 *   RELAY_EXE        the game's executable in its folder (what the relay compares between host and joiners)
 *   RELAY_HOST_NOTE, RELAY_JOIN_NOTE  what the Room row says the player does in the game to host and to join
 *
 * Online Server plays the game's own Internet games through a relay (runtime/win32/relay.c, recomp/relay), so nobody
 * opens a port, a firewall rule or a router mapping. No relay is built in: where it comes from is the Server row:
 *   Fly.io         an address typed or pasted (name.fly.dev, a bare Fly app name, or host:port), the player's own or a
 *                  friend's relay;
 *   Edgegap        a running Edgegap relay's address and :port;
 *   Edgegap Lobby  a group's lobby (edgegap-kit's) starts a relay near the host and tells joiners where it is and the
 *                  host's room code: nobody needs an Edgegap account;
 *   Your Edgegap   Play as host starts a relay near the player on their own Edgegap account (a joiner types the
 *                  host's relay); the game ending, or Quit here, offers to stop it, and Your Relay stops it any time.
 * The lobby's passphrase and the API token are kept in Application Support/RELAY_HOME/edgegap.json, readable by the
 * player alone, never in launcher.plist, a log or the game's environment (the game never sees them). */
#include <CommonCrypto/CommonDigest.h>
#include <objc/runtime.h>
#include <signal.h>
#include <sys/wait.h>
#include "edgegap_client.m"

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

@interface RLBlockTarget : NSObject                                /* a button's action as a block (the sheet's Cancel) */
@property (copy) void (^block)(void);
- (void)fire;
@end
@implementation RLBlockTarget
- (void)fire { if (self.block) self.block(); }
@end

/* the rows (made by rl_rows), the secrets, and a relay on the player's own account */
static DSRow *rlMode, *rlFrom, *rlAddr, *rlLobby, *rlAcct, *rlRole, *rlCode, *rlStop, *rlHostCode, *rlJoinCode, *rlApp, *rlVer;
static NSString *rlPass = @"", *rlToken = @"";
static NSDictionary *relay_running;                               /* request_id, address, location */
static NSString *relay_resolved, *code_resolved;                  /* Play: the relay the lobby or Edgegap gave; a joiner's code from the lobby */
static __weak NSView *rlView;
static const char *rlGameDir;

static NSString *rv(DSRow *r) { return r ? (r.choices[r.index][@"value"] ?: @"") : @""; }
static BOOL rl_on(void) { return [rv(rlMode) isEqualToString:@"relay"]; }
static NSString *rl_from(void) { return rv(rlFrom); }
static BOOL rl_join(void) { return [rv(rlRole) isEqualToString:@"join"]; }
static NSArray *one(NSString *value, NSString *label, NSString *note) { return @[@{@"value": value ?: @"", @"label": label ?: @"", @"note": note ?: @""}]; }
static NSString *rl_app(void) { NSString *a = eg_trim(rv(rlApp)); return a.length ? a : RELAY_APP; }
static NSString *rl_version(void) { NSString *v = eg_trim(rv(rlVer)); return v.length ? v : @"v1"; }

static NSString *rl_home(void)
{
    const char *e = getenv(RELAY_ENV("EDGEGAP_HOME"));
    if (e && *e) return @(e);
    NSString *as = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject ?: NSHomeDirectory();
    return [as stringByAppendingPathComponent:RELAY_HOME];
}
static NSString *secrets_path(void) { return [rl_home() stringByAppendingPathComponent:@"edgegap.json"]; }
static NSString *running_path(void) { return [rl_home() stringByAppendingPathComponent:@"edgegap-running.json"]; }
static NSDictionary *read_running(void)
{
    NSData *d = [NSData dataWithContentsOfFile:running_path()]; id j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    return [j isKindOfClass:NSDictionary.class] && [j[@"request_id"] isKindOfClass:NSString.class] ? j : nil;
}
static void rl_refresh(void);
static void save_running(NSDictionary *r)
{
    relay_running = r;
    if (r) {
        [NSFileManager.defaultManager createDirectoryAtPath:rl_home() withIntermediateDirectories:YES attributes:nil error:nil];
        [[NSJSONSerialization dataWithJSONObject:r options:0 error:nil] writeToFile:running_path() atomically:YES];
    } else [NSFileManager.defaultManager removeItemAtPath:running_path() error:nil];
    rl_refresh();
}
static void save_secrets(void) { eg_secrets_write(secrets_path(), @{@"passphrase": rlPass ?: @"", @"token": rlToken ?: @""}); }

/* the text rows' words, from what they hold */
static void rl_refresh(void)
{
    if (!rlFrom) return;
    NSString *from = rl_from(), *addr = eg_trim(rv(rlAddr)), *lob = eg_trim(rv(rlLobby));
    rlAddr.choices = one(addr, addr.length ? addr : @"(none)",
                         [from isEqualToString:@"edgegap"] ? @"A running Edgegap relay: name.pr.edgegap.net:31504 · press to paste"
                         : [from isEqualToString:@"account"] ? @"The host's relay, with its :port · press to type or paste"
                         : @"Yours or a friend's: name.fly.dev, or host:port · press to paste");
    rlLobby.choices = one(lob, lob.length ? lob : @"(none)", rlPass.length ? @"Passphrase saved · press to change either" : @"Press to type your group's lobby and passphrase");
    /* (no dots: the launcher's lettering has no bullet) */
    rlAcct.choices = one(@"", rlToken.length >= 8 ? [@"Token ending " stringByAppendingString:[rlToken substringFromIndex:rlToken.length - 4]] : rlToken.length ? @"Token saved" : @"(no API token)",
                         [NSString stringWithFormat:@"App %@ %@ · press to paste your token", rl_app(), rl_version()]);
    if (!valid_code(canon(rv(rlHostCode)))) rlHostCode.choices = one(new_code(), @"", @"");
    if (!rl_join()) rlCode.choices = one(@"", pretty(canon(rv(rlHostCode))), @"Friends join with this code · press for a new one");
    else {
        NSString *j = canon(rv(rlJoinCode));
        rlCode.choices = one(@"", j.length ? pretty(j) : @"(none)", [from isEqualToString:@"lobby"] ? @"The host's code · empty: the lobby tells it" : @"The host's room code · press to type it");
    }
    NSString *where = [relay_running[@"location"] length] ? [@"in " stringByAppendingString:relay_running[@"location"]] : [@"at " stringByAppendingString:relay_running[@"address"] ?: @""];
    rlStop.choices = one(@"", @"Stop It", [NSString stringWithFormat:@"Running %@ · billed while it runs", where]);
    for (DSRow *r in @[rlAddr, rlLobby, rlAcct, rlCode, rlStop]) r.index = 0;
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
    NSMutableArray *out = [NSMutableArray array]; for (NSTextField *t in tfs) [out addObject:eg_trim(t.stringValue)];
    return out;
}

/* Your Relay: Stop It (and the same at the game's end, or Quit here): off the main thread, then forgotten */
static BOOL rl_stop_now(NSString **err)
{
    if (!relay_running) return YES;
    __block BOOL ok = NO; __block NSString *e = nil; NSString *tok = rlToken, *rid = relay_running[@"request_id"];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ ok = eg_stop(tok, rid, &e); dispatch_semaphore_signal(done); });
    while (dispatch_semaphore_wait(done, DISPATCH_TIME_NOW)) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    if (ok) save_running(nil);
    if (err) *err = e;
    return ok;
}
static void rl_stop_failed(NSString *e)
{
    NSAlert *f = [NSAlert new]; f.messageText = @"Edgegap didn't stop your relay";
    f.informativeText = [NSString stringWithFormat:@"%@\n\nStop it in Edgegap's dashboard (deployment %@). It also stops itself once nobody has been on it for ten minutes.", e ?: @"", relay_running[@"request_id"]];
    [f runModal];
}
static void rl_offer_stop(void)
{
    if (!relay_running || getenv("DS_LAUNCHER_SHOT") || getenv("DS_TEST")) return;
    const char *answer = getenv("DS_LAUNCHER_STOP_ANSWER");          /* testing: stop or keep, without the question */
    if (answer) { fprintf(stderr, "launcher: the relay offered to stop: %s\n", answer);
                  if (!strcmp(answer, "stop")) { NSString *e = nil; if (!rl_stop_now(&e)) fprintf(stderr, "launcher: not stopped: %s\n", e.UTF8String); }
                  return; }
    NSString *where = [relay_running[@"location"] length] ? relay_running[@"location"] : relay_running[@"address"];
    NSAlert *a = [NSAlert new];
    a.messageText = [NSString stringWithFormat:@"Your Edgegap relay (%@) is still running, and Edgegap bills it while it runs.", where];
    a.informativeText = @"Stop it now? If friends are still in a game on it, keep it: it stops itself once nobody has been on it for ten minutes.";
    [a addButtonWithTitle:@"Stop It"]; [a addButtonWithTitle:@"Keep It Running"];
    [NSApp activateIgnoringOtherApps:YES];
    if ([a runModal] != NSAlertFirstButtonReturn) return;
    NSString *e = nil; if (!rl_stop_now(&e)) rl_stop_failed(e);
}

/* the Online Server rows, in the panel's order; the ones kept in launcher.plist go in `rows` too */
static NSArray<DSRow *> *rl_rows(NSDictionary *saved, NSMutableDictionary<NSString *, DSRow *> *rows, DSRow *mode, const char *game_dir)
{
    rlMode = mode; rlGameDir = game_dir;
    NSDictionary *sec = eg_secrets_read(secrets_path()); rlPass = sec[@"passphrase"] ?: @""; rlToken = sec[@"token"] ?: @"";
    relay_running = read_running();
    BOOL (^on)(void) = ^BOOL { return rl_on(); };
    rlFrom = [DSRow new]; rlFrom.title = @"Server";
    rlFrom.choices = @[@{@"value": @"fly", @"label": @"Fly.io", @"note": @"A relay's address: on Fly.io, or anywhere"},
                       @{@"value": @"edgegap", @"label": @"Edgegap", @"note": @"A running Edgegap relay: its address and :port"},
                       @{@"value": @"lobby", @"label": @"Edgegap Lobby", @"note": @"Your group's lobby starts the relay. No account needed"},
                       @{@"value": @"account", @"label": @"Your Edgegap", @"note": @"Hosting starts a relay on your own Edgegap account"}];
    rlFrom.index = 0; for (NSUInteger k = 0; k < rlFrom.choices.count; k++) if ([rlFrom.choices[k][@"value"] isEqual:saved[@"relay_from"]]) rlFrom.index = (NSInteger)k;
    rlFrom.shown = on;
    rlRole = [DSRow new]; rlRole.title = @"Room";
    rlRole.choices = @[@{@"value": @"host", @"label": @"Host a Room", @"note": RELAY_HOST_NOTE},
                       @{@"value": @"join", @"label": @"Join a Room", @"note": RELAY_JOIN_NOTE}];
    rlRole.index = [saved[@"relay_role"] isEqual:@"join"] ? 1 : 0; rlRole.shown = on;
    rlAddr = [DSRow new]; rlAddr.title = @"Relay"; rlAddr.choices = one(saved[@"relay_addr"] ?: @"", @"", @"");
    rlAddr.shown = ^BOOL { return rl_on() && ([@[@"fly", @"edgegap"] containsObject:rl_from()] || ([rl_from() isEqualToString:@"account"] && rl_join())); };
    rlLobby = [DSRow new]; rlLobby.title = @"Lobby"; rlLobby.choices = one(saved[@"lobby_url"] ?: @"", @"", @"");
    rlLobby.shown = ^BOOL { return rl_on() && [rl_from() isEqualToString:@"lobby"]; };
    rlAcct = [DSRow new]; rlAcct.title = @"Edgegap"; rlAcct.choices = one(@"", @"", @"");
    rlAcct.shown = ^BOOL { return rl_on() && [rl_from() isEqualToString:@"account"] && !rl_join(); };
    rlCode = [DSRow new]; rlCode.title = @"Room Code"; rlCode.choices = one(@"", @"", @""); rlCode.shown = on;
    rlStop = [DSRow new]; rlStop.title = @"Your Relay"; rlStop.choices = one(@"", @"", @"");
    rlStop.shown = ^BOOL { return relay_running != nil; };
    rlHostCode = [DSRow new]; rlHostCode.choices = one(valid_code(canon(saved[@"host_code"])) ? canon(saved[@"host_code"]) : new_code(), @"", @"");
    rlJoinCode = [DSRow new]; rlJoinCode.choices = one(saved[@"join_code"] ?: @"", @"", @"");
    rlApp = [DSRow new]; rlApp.choices = one(saved[@"eg_app"] ?: RELAY_APP, @"", @"");
    rlVer = [DSRow new]; rlVer.choices = one(saved[@"eg_version"] ?: @"v1", @"", @"");
    rows[@"relay_from"] = rlFrom; rows[@"relay_role"] = rlRole; rows[@"relay_addr"] = rlAddr; rows[@"lobby_url"] = rlLobby;
    rows[@"host_code"] = rlHostCode; rows[@"join_code"] = rlJoinCode; rows[@"eg_app"] = rlApp; rows[@"eg_version"] = rlVer;

    rlAddr.activate = ^{
        NSArray *got = rl_ask(@"Relay Address", [rl_from() isEqualToString:@"fly"] ? @"The relay everyone in the room uses (yours or a friend's): name.fly.dev, a Fly app's name, or host:port. Paste it with ⌘V."
                                                                                     : @"The relay's address with its port, as Edgegap shows it: name.pr.edgegap.net:31504. Paste it with ⌘V.",
                              @[@[@"Relay", rv(rlAddr), @"name.fly.dev or host:port", @NO]]);
        if (got) { rlAddr.choices = one(got[0], @"", @""); rl_refresh(); }
    };
    rlLobby.activate = ^{
        NSArray *got = rl_ask(@"Edgegap Lobby", @"Your group's lobby starts a relay near the host and tells everyone else where it is. Everyone in the group types the same address and passphrase. The passphrase stays on this Mac.",
                              @[@[@"Lobby address", rv(rlLobby), @"lobby.example.org", @NO], @[@"Passphrase", rlPass, @"the words your group chose", @YES]]);
        if (got) { rlLobby.choices = one(got[0], @"", @""); rlPass = got[1]; save_secrets(); rl_refresh(); }
    };
    rlAcct.activate = ^{
        NSArray *got = rl_ask(@"Your Edgegap", @"Hosting starts a relay near you on your own Edgegap account. Paste your API token (Edgegap: User Settings, Tokens): it stays on this Mac and goes only to Edgegap.",
                              @[@[@"API token", rlToken, @"paste your token", @YES], @[@"App", rl_app(), RELAY_APP, @NO], @[@"Version", rl_version(), @"v1", @NO]]);
        if (got) { rlToken = got[0]; rlApp.choices = one(got[1], @"", @""); rlVer.choices = one(got[2], @"", @""); save_secrets(); rl_refresh(); }
    };
    rlCode.activate = ^{
        if (!rl_join()) { rlHostCode.choices = one(new_code(), @"", @""); rl_refresh(); return; }
        NSArray *got = rl_ask(@"Room Code", @"The code the host gave you, like K7Q-M4P.", @[@[@"Room code", pretty(canon(rv(rlJoinCode))), @"K7Q-M4P", @NO]]);
        if (got) { rlJoinCode.choices = one(canon(got[0]), @"", @""); rl_refresh(); }
    };
    rlStop.activate = ^{
        NSAlert *a = [NSAlert new]; a.messageText = @"Stop your Edgegap relay?";
        a.informativeText = @"Anyone still in a game on it is dropped. Edgegap bills a relay while it runs.";
        [a addButtonWithTitle:@"Stop It"]; [a addButtonWithTitle:@"Cancel"];
        if ([a runModal] != NSAlertFirstButtonReturn) return;
        NSString *e = nil; if (!rl_stop_now(&e)) rl_stop_failed(e);
    };
    if (relay_running && rlToken.length && !getenv("DS_LAUNCHER_SHOT")) {   /* forgotten once Edgegap says it has stopped */
        NSString *rid = relay_running[@"request_id"], *tok = rlToken;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSString *e = nil; NSDictionary *st = eg_status(tok, rid, &e);
            if (st && [eg_state(st) isEqualToString:@"gone"]) dispatch_async(dispatch_get_main_queue(), ^{ if ([relay_running[@"request_id"] isEqual:rid]) save_running(nil); });
        });
    }
    rl_refresh();
    return @[rlFrom, rlAddr, rlLobby, rlAcct, rlRole, rlCode, rlStop];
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
    NSString *from = rlFrom.choices[rlFrom.index][@"label"];
    if (!rl_join()) return [NSString stringWithFormat:@"Online server · %@ · Host room %@", from, pretty(canon(rv(rlHostCode)))];
    NSString *j = canon(rv(rlJoinCode));
    return [NSString stringWithFormat:@"Online server · %@ · Join %@", from, j.length ? [@"room " stringByAppendingString:pretty(j)] : @"the lobby's room"];
}

/* Play: nil, or what is wrong with the Online Server rows */
static NSString *rl_check(void)
{
    if (!rl_on()) return nil;
    NSString *from = rl_from(), *relay = eg_trim(rv(rlAddr));
    BOOL lobby = [from isEqualToString:@"lobby"], own = [from isEqualToString:@"account"] && !rl_join();
    if (lobby && (!eg_trim(rv(rlLobby)).length || !rlPass.length)) return @"Type your group's lobby and passphrase: Multiplayer, Lobby.";
    if (own && !rlToken.length) return @"Paste your Edgegap API token: Multiplayer, Edgegap.";
    if (!lobby && !own && !relay.length) return @"Paste the relay's address: Multiplayer, Relay.";
    if (!lobby && !own && ![from isEqualToString:@"fly"] && ![relay containsString:@":"]) return @"An Edgegap relay's address has its port, like name.pr.edgegap.net:31504.";
    if (!rl_join()) return nil;
    NSString *code = canon(rv(rlJoinCode));
    if (!code.length && lobby) return nil;                         /* the lobby knows the host's room */
    if (!code.length) return @"Type the host's room code: Multiplayer, Room Code.";
    if (!valid_code(code)) return [NSString stringWithFormat:@"A room code is %d letters and digits (no vowels, and no 0, 1 or 5), like K7Q-M4P.", CODE_LEN];
    return nil;
}

/* Play with the lobby or the player's own account: the relay's address (and, for a joiner with no code typed, the
 * host's room from the lobby). Blocks (a background queue); progress(sentence) as it goes. YES, or NO and *err. */
static BOOL rl_resolve(BOOL (^cancelled)(void), void (^progress)(NSString *), NSString **err)
{
    NSString *from = rl_from(); relay_resolved = code_resolved = nil;
    if ([from isEqualToString:@"lobby"]) {
        NSString *url = eg_trim(rv(rlLobby)), *pass = rlPass; NSDictionary *s;
        if (!rl_join()) {
            progress(@"Asking the lobby for a relay");
            if (!(s = eg_lobby_start(url, pass, RELAY_GAME, canon(rv(rlHostCode)), err))) return NO;
            if (![s[@"status"] isEqual:@"ready"]) progress(@"The lobby is starting a relay near you");
        } else {
            progress(@"Asking the lobby where the relay is");
            if (!(s = eg_lobby_session(url, pass, RELAY_GAME, err))) { if (!*err) *err = @"No relay is running at the lobby yet. The host plays first."; return NO; }
            if (![s[@"status"] isEqual:@"ready"]) progress(@"The host's relay is still starting");
        }
        if (!(s = eg_lobby_wait(url, pass, RELAY_GAME, 600, cancelled, err))) return NO;
        relay_resolved = s[@"address"]; code_resolved = [s[@"code"] isKindOfClass:NSString.class] ? s[@"code"] : nil;
        if (rl_join() && !canon(rv(rlJoinCode)).length && !valid_code(canon(code_resolved))) { *err = @"The lobby doesn't know the host's room code. Type it under Room Code."; return NO; }
        return YES;
    }
    if ([from isEqualToString:@"account"] && !rl_join()) {
        NSString *token = rlToken;
        if (relay_running) {                                       /* one already running: used again while Edgegap says it is ready */
            progress(@"Checking your relay");
            NSString *e = nil; NSDictionary *st = eg_status(token, relay_running[@"request_id"], &e);
            if (st && [eg_state(st) isEqualToString:@"ready"]) { NSDictionary *ep = eg_endpoint(st, @"gameport", &e); if (ep) { relay_resolved = ep[@"address"]; return YES; } }
        }
        progress(@"Finding your public address");
        NSString *ip = eg_public_ip(err); if (!ip) return NO;
        progress(@"Asking Edgegap for a relay near you");
        NSString *rid = eg_deploy(token, rl_app(), rl_version(), @[ip], @[RELAY_GAME, @"launcher"], err);
        if (!rid) return NO;
        NSDictionary *pending = @{@"request_id": rid, @"address": @"", @"location": @""};
        dispatch_sync(dispatch_get_main_queue(), ^{ save_running(pending); });   /* remembered at once: Cancel or a crash still offers to stop it */
        progress(@"Edgegap is starting your relay");
        NSDictionary *st = eg_wait_ready(token, rid, 600, cancelled, err); if (!st) return NO;
        NSDictionary *ep = eg_endpoint(st, @"gameport", err); if (!ep) return NO;
        relay_resolved = ep[@"address"];
        NSDictionary *run = @{@"request_id": rid, @"address": ep[@"address"], @"location": ep[@"location"] ?: @""};
        dispatch_sync(dispatch_get_main_queue(), ^{ save_running(run); });
    }
    return YES;
}

/* Play: the checks, then (for the lobby or the player's own account) a sheet over the window while the relay gets
 * ready, with Cancel; go() once it is. */
static void rl_play(NSWindow *w, void (^go)(void))
{
    NSString *bad = rl_check();
    if (bad) { NSAlert *a = [NSAlert new]; a.messageText = @"Online Server"; a.informativeText = bad; [a runModal]; return; }
    NSString *from = rl_from();
    BOOL fetch = rl_on() && ([from isEqualToString:@"lobby"] || ([from isEqualToString:@"account"] && !rl_join()));
    if (!fetch) { relay_resolved = code_resolved = nil; go(); return; }
    NSPanel *sheet = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 420, 128) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    NSTextField *label = [NSTextField labelWithString:@"Getting a relay ready"]; label.frame = NSMakeRect(64, 76, 340, 34); label.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    NSTextField *sub = [NSTextField labelWithString:@"It can take a minute."]; sub.frame = NSMakeRect(64, 56, 340, 20); sub.textColor = NSColor.secondaryLabelColor;
    NSProgressIndicator *spin = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(22, 82, 28, 28)]; spin.style = NSProgressIndicatorStyleSpinning; [spin startAnimation:nil];
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:nil action:nil]; cancel.frame = NSMakeRect(310, 12, 96, 32); cancel.keyEquivalent = @"\033";
    for (NSView *x in @[label, sub, spin, cancel]) [sheet.contentView addSubview:x];
    __block BOOL stopped = NO; __weak NSWindow *ww = w;
    RLBlockTarget *tgt = [RLBlockTarget new]; tgt.block = ^{ stopped = YES; [ww endSheet:sheet]; };
    cancel.target = tgt; cancel.action = @selector(fire);
    objc_setAssociatedObject(cancel, "rl_target", tgt, OBJC_ASSOCIATION_RETAIN);
    [w beginSheet:sheet completionHandler:nil];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *err = nil;
        BOOL ok = rl_resolve(^BOOL { return stopped; }, ^(NSString *t) { dispatch_async(dispatch_get_main_queue(), ^{ label.stringValue = t; }); }, &err);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (stopped) {                                         /* cancelled: a relay started for this Play and never used is stopped */
                if (relay_running && ![relay_running[@"address"] length]) { NSString *e = nil; rl_stop_now(&e); }
                relay_resolved = code_resolved = nil; return;
            }
            [ww endSheet:sheet];
            if (!ok) {
                if (relay_running && ![relay_running[@"address"] length]) { NSString *e = nil; rl_stop_now(&e); }   /* never became ready */
                NSAlert *a = [NSAlert new]; a.messageText = @"Online Server"; a.informativeText = err ?: @"Couldn't get a relay."; [a runModal]; return;
            }
            if ([from isEqualToString:@"account"] && !getenv("DS_LAUNCHER_PLAY")) {   /* friends without the lobby need the relay and the room code */
                NSString *code = pretty(canon(rv(rlHostCode))), *invite = [NSString stringWithFormat:@"Relay %@, room %@", relay_resolved, code];
                NSAlert *a = [NSAlert new]; a.messageText = @"Your relay is ready";
                a.informativeText = [NSString stringWithFormat:@"%@%@. Friends choose Server: Edgegap, paste the relay under Relay, and join room %@.",
                                     relay_resolved, [relay_running[@"location"] length] ? [NSString stringWithFormat:@" (%@)", relay_running[@"location"]] : @"", code];
                [a addButtonWithTitle:@"Copy and Play"]; [a addButtonWithTitle:@"Play"];
                if ([a runModal] == NSAlertFirstButtonReturn) { [NSPasteboard.generalPasteboard clearContents]; [NSPasteboard.generalPasteboard setString:invite forType:NSPasteboardTypeString]; }
            }
            go();
        });
    });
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
                                        RELAY_ENV("RELAY_STATUS"), "CRASHLOG_PRIVATE"};
    for (size_t k = 0; k < sizeof names / sizeof *names; k++) unsetenv(names[k]);
    if (!rl_on()) return;
    NSString *relay = relay_resolved ?: eg_trim(rv(rlAddr));
    if ([rl_from() isEqualToString:@"fly"] && ![relay containsString:@"."] && ![relay containsString:@":"]) relay = [relay stringByAppendingString:@".fly.dev"];   /* a bare Fly app name */
    setenv(RELAY_ENV("RELAY"), relay.UTF8String, 1);
    if (!rl_join()) { setenv(RELAY_ENV("ROOM"), "host", 1); setenv(RELAY_ENV("RELAY_CODE"), canon(rv(rlHostCode)).UTF8String, 1); }
    else setenv(RELAY_ENV("ROOM"), (canon(rv(rlJoinCode)).length ? canon(rv(rlJoinCode)) : canon(code_resolved)).UTF8String, 1);
    setenv(RELAY_ENV("RELAY_NAME"), RELAY_TITLE.UTF8String, 1);
    setenv(RELAY_ENV("RELAY_BUILD"), rl_build_id().UTF8String, 1);
    setenv(RELAY_ENV("RELAY_STATUS"), [data stringByAppendingPathComponent:@"relay-status.txt"].UTF8String, 1);
    NSMutableArray *priv = [NSMutableArray array];                 /* the crash log keeps the relay and the lobby out of a report */
    for (NSString *addr in @[relay, eg_trim(rv(rlAddr)), eg_trim(rv(rlLobby))]) {
        if (!addr.length) continue;
        [priv addObject:addr];
        NSString *h = [addr containsString:@"://"] ? [NSURL URLWithString:addr].host : [addr componentsSeparatedByString:@":"].firstObject;
        if (h.length && ![h isEqualToString:@"localhost"] && ![h hasPrefix:@"127."]) [priv addObject:h];
    }
    setenv("CRASHLOG_PRIVATE", [priv componentsJoinedByString:@"\n"].UTF8String, 1);
}
/* main.m, once the game's own process is started: with a relay running on the player's account, this one waits (no
 * window, no Dock icon) for the game to end, then offers to stop the relay. Otherwise it returns at once. */
void ds_launcher_watch(pid_t pid)
{
    if (!relay_running || !rl_on() || getenv("DS_TEST") || getenv("DS_LAUNCHER_SHOT")) return;
    [launch_anim invalidate]; launch_anim = nil; [launch_window orderOut:nil]; launch_window = nil;
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    int st = 0; pid_t r; while ((r = waitpid(pid, &st, 0)) < 0 && errno == EINTR) {}
    if (r < 0) while (kill(pid, 0) == 0 || errno == EPERM) usleep(500000);   /* not this process's child: watched until it is gone */
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    relay_running = read_running();                                /* (stopped from somewhere else meanwhile: nothing to offer) */
    rl_offer_stop();
}
