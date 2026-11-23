// burl router: the menu bar item (plan 1629, ROUTER-9c; REVIEW 1679, Paul's rulings M1-M4).
//
// Objective-C because a menu bar item is NSStatusItem, which Crystal and raylib cannot make (M1). It is a
// thin shell: everything it knows about the router comes from `burl-backend router menu`, one JSON line
// (title, running, serving, waiting, attention, socket), and every action it takes is another program's:
//
//   Open the router window   burl-router, beside this program in Contents/MacOS
//   Start the service        burl-backend router (or launchctl kickstart, when the agent is installed)
//   Stop the service         {"cmd":"stop"} over the control socket (a clean exit; the service's launchd
//                            agent restarts only after a crash, so it stays stopped)
//   Start at login           router-agent install|uninstall, which writes the two launchd agents
//   Quit burl router         stop the service, then quit (M2 = B: Quit also stops the service)
//
// Not compiled or run anywhere yet: nothing here has seen a Mac (ROUTER-9e). Keep it plain.

#import <Cocoa/Cocoa.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#include <sys/file.h>
#include <fcntl.h>

static NSString *const kServiceLabel = @"org.burl.router";
static const NSTimeInterval kRefresh = 2.0;

static NSString *ProgramDir(void) {
  return [[[NSBundle mainBundle] executablePath] stringByDeletingLastPathComponent];
}

static NSString *ProgramPath(NSString *name) {
  return [ProgramDir() stringByAppendingPathComponent:name];
}

// Runs a program to completion and returns its standard output, or nil when it cannot run. `status` and
// `errorText` say how it ended.
static NSString *RunTool(NSString *path, NSArray<NSString *> *args, int *status, NSString **errorText) {
  NSTask *task = [[NSTask alloc] init];
  task.executableURL = [NSURL fileURLWithPath:path];
  task.arguments = args;
  NSPipe *out = [NSPipe pipe];
  NSPipe *err = [NSPipe pipe];
  task.standardOutput = out;
  task.standardError = err;
  NSError *launchError = nil;
  if (![task launchAndReturnError:&launchError]) {
    if (errorText) *errorText = launchError.localizedDescription;
    if (status) *status = -1;
    return nil;
  }
  NSData *outData = [out.fileHandleForReading readDataToEndOfFile];
  NSData *errData = [err.fileHandleForReading readDataToEndOfFile];
  [task waitUntilExit];
  if (status) *status = task.terminationStatus;
  if (errorText) *errorText = [[NSString alloc] initWithData:errData encoding:NSUTF8StringEncoding];
  return [[NSString alloc] initWithData:outData encoding:NSUTF8StringEncoding];
}

// Sends one JSON line to the control socket and returns the one line it answers, or nil.
static NSString *ControlCall(NSString *socketPath, NSString *line) {
  int fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0) return nil;
  struct sockaddr_un addr;
  memset(&addr, 0, sizeof addr);
  addr.sun_family = AF_UNIX;
  const char *path = socketPath.fileSystemRepresentation;
  if (strlen(path) >= sizeof addr.sun_path) { close(fd); return nil; }
  strcpy(addr.sun_path, path);
  struct timeval timeout = {2, 0};
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout);
  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof timeout);
  if (connect(fd, (struct sockaddr *)&addr, sizeof addr) != 0) { close(fd); return nil; }
  NSData *request = [[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
  if (write(fd, request.bytes, request.length) < 0) { close(fd); return nil; }
  NSMutableData *reply = [NSMutableData data];
  char buffer[512];
  ssize_t n;
  while ((n = read(fd, buffer, sizeof buffer)) > 0) {
    [reply appendBytes:buffer length:(NSUInteger)n];
    if (memchr(buffer, '\n', (size_t)n)) break;
  }
  close(fd);
  return reply.length ? [[NSString alloc] initWithData:reply encoding:NSUTF8StringEncoding] : nil;
}

// A small router glyph, drawn so the item needs no image file. A template, so macOS tints it for light and
// dark menu bars.
static NSImage *Glyph(void) {
  NSImage *image = [NSImage imageWithSize:NSMakeSize(20, 16) flipped:NO drawingHandler:^BOOL(NSRect rect) {
    [[NSColor blackColor] setStroke];
    [[NSColor blackColor] setFill];
    NSBezierPath *body = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(2, 2, 16, 6) xRadius:1.5 yRadius:1.5];
    body.lineWidth = 1.5;
    [body stroke];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(5, 4, 2, 2)] fill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(9, 4, 2, 2)] fill];
    NSBezierPath *wave = [NSBezierPath bezierPath];
    wave.lineWidth = 1.5;
    [wave moveToPoint:NSMakePoint(6, 10)];
    [wave curveToPoint:NSMakePoint(14, 10) controlPoint1:NSMakePoint(8, 15) controlPoint2:NSMakePoint(12, 15)];
    [wave stroke];
    return YES;
  }];
  image.template = YES;
  return image;
}

@interface Helper : NSObject <NSApplicationDelegate, NSMenuDelegate>
@property(strong) NSStatusItem *item;
@property(strong) NSDictionary *model;
@end

@implementation Helper

- (void)applicationDidFinishLaunching:(NSNotification *)note {
  self.item = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
  self.item.button.image = Glyph();
  self.item.button.imagePosition = NSImageLeft;
  NSMenu *menu = [[NSMenu alloc] init];
  menu.delegate = self;
  self.item.menu = menu;
  [self refresh];
  [NSTimer scheduledTimerWithTimeInterval:kRefresh target:self selector:@selector(refresh) userInfo:nil repeats:YES];
}

// Asks `burl-backend router menu`, off the main thread, and draws what it says.
- (void)refresh {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSString *line = RunTool(ProgramPath(@"burl-backend"), @[@"router", @"menu"], NULL, NULL);
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *model = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    dispatch_async(dispatch_get_main_queue(), ^{
      self.model = [model isKindOfClass:[NSDictionary class]] ? model : @{@"title": @"burl router - not running", @"running": @NO};
      [self draw];
    });
  });
}

- (void)draw {
  BOOL running = [self.model[@"running"] boolValue];
  BOOL attention = [self.model[@"attention"] boolValue];
  self.item.button.title = running ? [NSString stringWithFormat:@" %ld", (long)[self.model[@"serving"] integerValue]] : @"";
  self.item.button.alphaValue = running ? 1.0 : 0.4;
  self.item.button.contentTintColor = attention ? [NSColor systemOrangeColor] : nil;
}

- (BOOL)agentInstalled {
  int status = 1;
  RunTool(ProgramPath(@"router-agent"), @[@"installed"], &status, NULL);
  return status == 0;
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
  [menu removeAllItems];
  BOOL running = [self.model[@"running"] boolValue];
  NSMenuItem *header = [menu addItemWithTitle:self.model[@"title"] ?: @"burl router" action:nil keyEquivalent:@""];
  header.enabled = NO;
  [menu addItem:[NSMenuItem separatorItem]];
  [self addItem:@"Open the router window" action:@selector(openWindow) to:menu];
  [menu addItem:[NSMenuItem separatorItem]];
  [self addItem:running ? @"Stop the service" : @"Start the service" action:running ? @selector(stopService) : @selector(startService) to:menu];
  NSMenuItem *login = [self addItem:@"Start at login" action:@selector(toggleLogin) to:menu];
  login.state = [self agentInstalled] ? NSControlStateValueOn : NSControlStateValueOff;
  [menu addItem:[NSMenuItem separatorItem]];
  [self addItem:@"Quit burl router" action:@selector(quit) to:menu];
}

- (NSMenuItem *)addItem:(NSString *)title action:(SEL)action to:(NSMenu *)menu {
  NSMenuItem *item = [menu addItemWithTitle:title action:action keyEquivalent:@""];
  item.target = self;
  return item;
}

- (void)openWindow {
  NSTask *task = [[NSTask alloc] init];
  task.executableURL = [NSURL fileURLWithPath:ProgramPath(@"burl-router")];
  [task launchAndReturnError:nil];
}

- (void)startService {
  if ([self agentInstalled]) {
    NSString *target = [NSString stringWithFormat:@"gui/%d/%@", getuid(), kServiceLabel];
    RunTool(@"/bin/launchctl", @[@"kickstart", @"-k", target], NULL, NULL);
  } else {
    NSString *log = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/burl/router.log"];
    [[NSFileManager defaultManager] createDirectoryAtPath:log.stringByDeletingLastPathComponent
                              withIntermediateDirectories:YES attributes:nil error:nil];
    if (![[NSFileManager defaultManager] fileExistsAtPath:log]) [[NSFileManager defaultManager] createFileAtPath:log contents:nil attributes:nil];
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:log];
    [handle seekToEndOfFile];
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:ProgramPath(@"burl-backend")];
    task.arguments = @[@"router"];
    task.standardOutput = handle;
    task.standardError = handle;
    [task launchAndReturnError:nil];
  }
  [self performSelector:@selector(refresh) withObject:nil afterDelay:1.0];
}

- (void)stopService {
  NSString *socket = self.model[@"socket"];
  if (socket) ControlCall(socket, @"{\"cmd\":\"stop\"}");
  [self performSelector:@selector(refresh) withObject:nil afterDelay:1.0];
}

- (void)toggleLogin {
  BOOL installed = [self agentInstalled];
  int status = 0;
  NSString *errorText = nil;
  RunTool(ProgramPath(@"router-agent"), @[installed ? @"uninstall" : @"install"], &status, &errorText);
  if (status != 0) {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = installed ? @"burl router could not stop starting at login" : @"burl router could not start at login";
    alert.informativeText = errorText.length ? errorText : @"The agent could not be changed.";
    [alert runModal];
  }
}

// Quit stops the service too (Paul, REVIEW 1679 M2): one thing to quit.
- (void)quit {
  NSString *socket = self.model[@"socket"];
  if ([self.model[@"running"] boolValue] && socket) ControlCall(socket, @"{\"cmd\":\"stop\"}");
  [NSApp terminate:nil];
}

@end

// One helper per user (REVIEW 1693: ticking Start at login with the app already open made launchd start a second one,
// and two icons showed). The first holds an exclusive lock on a file for as long as it lives; a second finds it held
// and quits quietly with status 0. The lock goes when the process does, even after a crash, so nothing stale is left.
// The descriptor is left open on purpose, and close-on-exec so a program the helper starts (the service) does not
// inherit it and keep the lock after the helper is gone.
static BOOL TakeSingleInstanceLock(void) {
  NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/burl"];
  [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
  int fd = open([[dir stringByAppendingPathComponent:@"router-helper.lock"] fileSystemRepresentation], O_RDWR | O_CREAT | O_CLOEXEC, 0600);
  if (fd < 0) return YES;  // cannot tell: better two icons than none
  return flock(fd, LOCK_EX | LOCK_NB) == 0;
}

int main(int argc, const char *argv[]) {
  @autoreleasepool {
    if (!TakeSingleInstanceLock()) return 0;
    NSApplication *app = [NSApplication sharedApplication];
    app.activationPolicy = NSApplicationActivationPolicyAccessory;
    Helper *helper = [[Helper alloc] init];
    app.delegate = helper;
    [app run];
  }
  return 0;
}
