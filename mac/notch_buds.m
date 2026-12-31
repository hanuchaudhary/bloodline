// Nothing and CMF earbuds over IOBluetooth, for buds.blood. Its state belongs to the main thread; every wait is asynchronous.
// Never log a device address.
#import <Foundation/Foundation.h>
#import <IOBluetooth/IOBluetooth.h>
#include <fcntl.h>
#include <stdint.h>
#include <sys/socket.h>
#include <unistd.h>

enum { LINK_NONE, LINK_AWAY, LINK_CONNECTING, LINK_CONNECTED, LINK_FAILED };
enum { CHANNEL_SHUT, CHANNEL_OPENING, CHANNEL_OPEN };

@interface NotchBuds : NSObject <IOBluetoothRFCOMMChannelDelegate>
@end

static NotchBuds *buds;
static int wake_fds[2] = {-1, -1};
static IOBluetoothSDPUUID *service;
static IOBluetoothDevice *device;
static IOBluetoothRFCOMMChannel *channel;
static IOBluetoothUserNotification *connects, *disconnects;
static NSMutableData *received;
static int link_state, channel_state;
static bool fresh_records;  // The channel number was read since the last failure
static uint64_t dial;       // Counts connection attempts, so an old timeout does nothing

// IOBluetooth may call back on a queue of its own.
static void on_main(dispatch_block_t body) { dispatch_async(dispatch_get_main_queue(), body); }

static void wake(void) {
    char one = 1;
    (void)write(wake_fds[1], &one, 1);
}

static bool is_buds(IOBluetoothDevice *d) {
    if ([d getServiceRecordForUUID:service]) return true;
    if (d.deviceClassMajor == kBluetoothDeviceClassMajorPhone || d.deviceClassMajor == kBluetoothDeviceClassMajorComputer) return false;
    return [d.name hasPrefix:@"CMF"] || [d.name hasPrefix:@"Nothing"];
}

static void drop_channel(void) {
    IOBluetoothRFCOMMChannel *was = channel;
    channel = nil;
    channel_state = CHANNEL_SHUT;
    [was setDelegate:nil];
    [was closeChannel];
}

static void set_connected(bool on) {
    [disconnects unregister];
    disconnects = on ? [device registerForDisconnectNotification:buds selector:@selector(left:device:)] : nil;
    if (!on) drop_channel();
    fresh_records = false;
    link_state = on ? LINK_CONNECTED : LINK_AWAY;
}

// Picks the connected earbuds, else the ones used last.
static void pick(void) {
    IOBluetoothDevice *best = nil;
    for (IOBluetoothDevice *d in [IOBluetoothDevice pairedDevices]) {
        if (!is_buds(d)) continue;
        if (d.isConnected) { best = d; break; }
        NSDate *mine = d.recentAccessDate, *theirs = best.recentAccessDate;
        if (!best || (mine && (!theirs || [mine compare:theirs] == NSOrderedDescending))) best = d;
    }
    if (link_state == LINK_CONNECTED && device.isConnected) return;
    if (link_state == LINK_CONNECTING && !best.isConnected) return;
    bool same = best && [best isEqual:device];
    if (same && !best.isConnected && link_state != LINK_CONNECTED) return;
    device = best;
    if (best) set_connected(best.isConnected);
    else { drop_channel(); link_state = LINK_NONE; }
}

static void open_channel(void) {
    BluetoothRFCOMMChannelID number = 0;
    IOBluetoothSDPServiceRecord *record = [device getServiceRecordForUUID:service];
    IOBluetoothRFCOMMChannel *opened = nil;
    if (!record || [record getRFCOMMChannelID:&number] != kIOReturnSuccess
        || [device openRFCOMMChannelAsync:&opened withChannelID:number delegate:buds] != kIOReturnSuccess) {
        channel_state = CHANNEL_SHUT;
        fresh_records = false;
        wake();
        return;
    }
    if (channel_state != CHANNEL_SHUT) channel = opened;
}

@implementation NotchBuds

- (void)arrived:(IOBluetoothUserNotification *)note device:(IOBluetoothDevice *)d {
    on_main(^{
        if (link_state == LINK_CONNECTED || !is_buds(d)) return;
        device = d;
        set_connected(true);
        wake();
    });
}

- (void)left:(IOBluetoothUserNotification *)note device:(IOBluetoothDevice *)d {
    on_main(^{
        if (![d isEqual:device]) return;
        set_connected(false);
        wake();
    });
}

- (void)connectionComplete:(IOBluetoothDevice *)d status:(IOReturn)status {
    on_main(^{
        if (link_state != LINK_CONNECTING || ![d isEqual:device]) return;
        if (status == kIOReturnSuccess || d.isConnected) set_connected(true);
        else link_state = LINK_FAILED;
        wake();
    });
}

- (void)sdpQueryComplete:(IOBluetoothDevice *)d status:(IOReturn)status {
    on_main(^{
        if (channel_state != CHANNEL_OPENING || channel || ![d isEqual:device]) return;
        fresh_records = status == kIOReturnSuccess;
        open_channel();
    });
}

- (void)remoteNameRequestComplete:(IOBluetoothDevice *)d status:(IOReturn)status {}

- (void)rfcommChannelOpenComplete:(IOBluetoothRFCOMMChannel *)c status:(IOReturn)status {
    on_main(^{
        if (channel && c != channel) return;
        if (status == kIOReturnSuccess) {
            channel = c;
            channel_state = CHANNEL_OPEN;
            received.length = 0;
        } else {
            fresh_records = false;
            drop_channel();
        }
        wake();
    });
}

- (void)rfcommChannelData:(IOBluetoothRFCOMMChannel *)c data:(void *)bytes length:(size_t)n {
    NSData *copy = [NSData dataWithBytes:bytes length:n];
    on_main(^{
        if (c != channel || received.length + copy.length > 65536) return;
        [received appendData:copy];
        wake();
    });
}

- (void)rfcommChannelClosed:(IOBluetoothRFCOMMChannel *)c {
    on_main(^{
        if (c != channel) return;
        channel = nil;
        channel_state = CHANNEL_SHUT;
        fresh_records = false;
        wake();
    });
}

- (void)rfcommChannelWriteComplete:(IOBluetoothRFCOMMChannel *)c refcon:(void *)copy status:(IOReturn)status {
    free(copy);
}

@end

// Returns the descriptor to watch, or -1. macOS kills a process that uses Bluetooth without the usage text, so a bare
// binary never touches it.
int32_t notch_buds_start(void) {
    @autoreleasepool {
        if (![NSBundle.mainBundle objectForInfoDictionaryKey:@"NSBluetoothAlwaysUsageDescription"]) return -1;
        if (buds) return wake_fds[0];
        if (socketpair(AF_UNIX, SOCK_STREAM, 0, wake_fds) != 0) return -1;
        for (int i = 0; i < 2; i++) {
            fcntl(wake_fds[i], F_SETFL, O_NONBLOCK);
            fcntl(wake_fds[i], F_SETFD, FD_CLOEXEC);
        }
        static const uint8_t uuid[16] = {0xae, 0xac, 0x4a, 0x03, 0xdf, 0xf5, 0x49, 0x8f,
                                         0x84, 0x3a, 0x34, 0x48, 0x7c, 0xf1, 0x33, 0xeb};
        service = [IOBluetoothSDPUUID uuidWithBytes:uuid length:sizeof uuid];
        received = [NSMutableData data];
        buds = [NotchBuds new];
        pick();
        connects = [IOBluetoothDevice registerForConnectNotifications:buds selector:@selector(arrived:device:)];
        return wake_fds[0];
    }
}

void notch_buds_look(void) {
    @autoreleasepool {
        if (buds) pick();
    }
}

// Writes the name. Returns the link in bits 0 to 7, the channel in 8 to 15, and the name's length above.
uint32_t notch_buds_state(uint8_t *name, size_t cap) {
    @autoreleasepool {
        if (!device) return LINK_NONE;
        NSUInteger n = 0;
        [device.name getBytes:name maxLength:cap usedLength:&n encoding:NSUTF8StringEncoding options:0
                        range:NSMakeRange(0, device.name.length) remainingRange:NULL];
        return (uint32_t)link_state | (uint32_t)channel_state << 8 | (uint32_t)n << 16;
    }
}

void notch_buds_connect(void) {
    @autoreleasepool {
        if (!device || link_state == LINK_CONNECTED || link_state == LINK_CONNECTING) return;
        link_state = LINK_CONNECTING;
        uint64_t mine = ++dial;
        IOReturn r = [device openConnection:buds];
        if (r != kIOReturnSuccess) {
            if (device.isConnected) set_connected(true);
            else link_state = LINK_FAILED;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (mine != dial || link_state != LINK_CONNECTING) return;
            link_state = LINK_FAILED;
            wake();
        });
        wake();
    }
}

void notch_buds_disconnect(void) {
    @autoreleasepool {
        if (link_state != LINK_CONNECTED) return;
        drop_channel();
        IOBluetoothDevice *d = device;
        // The only blocking call, so it runs elsewhere. The disconnect notification follows.
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ [d closeConnection]; });
    }
}

// Opens the control channel, first asking the earbuds for its number when that may be out of date.
void notch_buds_open(void) {
    @autoreleasepool {
        drop_channel();
        // Opening would otherwise connect earbuds that have just left.
        if (link_state != LINK_CONNECTED || !device.isConnected) { wake(); return; }
        channel_state = CHANNEL_OPENING;
        if (!fresh_records && [device performSDPQuery:buds] == kIOReturnSuccess) return;
        open_channel();
    }
}

bool notch_buds_write(const uint8_t *bytes, size_t n) {
    @autoreleasepool {
        if (channel_state != CHANNEL_OPEN || n > channel.getMTU) return false;
        void *copy = malloc(n);  // Freed once sent
        if (!copy) return false;
        memcpy(copy, bytes, n);
        if ([channel writeAsync:copy length:(UInt16)n refcon:copy] == kIOReturnSuccess) return true;
        free(copy);
        return false;
    }
}

// Clears the wake-up and moves received bytes to `out`.
uint64_t notch_buds_take(uint8_t *out, size_t cap) {
    @autoreleasepool {
        char drain[64];
        while (read(wake_fds[0], drain, sizeof drain) > 0) {}
        size_t n = MIN(cap, received.length);
        if (!n) return 0;
        memcpy(out, received.bytes, n);
        [received replaceBytesInRange:NSMakeRange(0, n) withBytes:NULL length:0];
        return n;
    }
}
