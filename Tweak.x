// FBMagic - tự tích sẵn các nhóm trong màn "Thêm nhóm" của app Facebook
// Bạn vẫn tự mở màn chia sẻ; tweak chỉ bấm hộ các ô và nút Lưu (tối đa 10 nhóm như FB cho phép).

#import <UIKit/UIKit.h>
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <notify.h>

// ===== CẤU HÌNH =====
static NSArray<NSString *> *GroupList(void) {
    return @[
        @"CHO THUÊ NHÀ CHUNG CƯ HÀ ĐÔNG GIÁ RẺ",
        @"CHO THUÊ NHÀ HÀ ĐÔNG - HÀ NỘI",
    ];
}
// Cài đặt: chỉnh trong Cài đặt iOS → CopyHTPN → mục FBMagic.
// SpringBoard chép sang <app>/tmp/CopyHTPN/settings.plist mỗi khi làm mới dữ liệu cho Facebook.
// Crane (nhiều nick): NSHomeDirectory bị đổi → tìm ngược lên thư mục có tmp/CopyHTPN (CopyHTPN ghi vào container gốc)
static NSString *ClientHome(void) {
    static NSString *found;
    if (found) return found;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *starts = [NSMutableArray arrayWithObject:NSHomeDirectory()];
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    for (NSString *k in @[ @"HOME", @"CFFIXED_USER_HOME" ]) if ([env[k] length]) [starts addObject:env[k]];
    [starts addObject:NSTemporaryDirectory().stringByStandardizingPath.stringByDeletingLastPathComponent];
    for (NSString *start in starts) {
        NSString *d = start.stringByStandardizingPath;
        for (int up = 0; up < 8 && d.pathComponents.count > 3; up++, d = d.stringByDeletingLastPathComponent)
            if ([fm fileExistsAtPath:[d stringByAppendingPathComponent:@"tmp/CopyHTPN/settings.plist"]]) { found = d; return found; }
    }
    return NSHomeDirectory();
}

static NSDictionary *Settings(void) {
    static NSDictionary *cache; static CFAbsoluteTime at = 0;
    if (!cache || CFAbsoluteTimeGetCurrent() - at > 5) {
        cache = [NSDictionary dictionaryWithContentsOfFile:[ClientHome() stringByAppendingPathComponent:@"tmp/CopyHTPN/settings.plist"]] ?: @{};
        at = CFAbsoluteTimeGetCurrent();
    }
    return cache;
}
static id Pref(NSString *k, id def) {
    id v = Settings()[k];
    if (!v) { id all = Settings()[@"allPrefs"]; if ([all isKindOfClass:NSDictionary.class]) v = all[k]; }
    return v ?: def;
}
#define kPickFirstN   ((int)MIN(MAX([Pref(@"fbmGroupCount", @8) intValue], 1), 10))  // tích N nhóm trên cùng
#define kAutoSave     ([Pref(@"fbmAutoSave", @YES) boolValue])                       // tự bấm Lưu
#define kShowDebug    ([Pref(@"fbmShowStatus", @NO) boolValue])                      // thanh trạng thái
#define kFabEnabled   ([Pref(@"fbmEnabled", @YES) boolValue])                        // nút đũa
#define kPasteDelay   ([Pref(@"fbmPasteDelay", @3.5) doubleValue])                   // chờ sau lần dán cuối
// Facebook hay đổi chữ giữa các bản: mỗi mục có nhiều cách gọi (so khớp không dấu)
static NSArray<NSString *> *ScreenTitles(void) { return @[ @"Thêm nhóm", @"Chọn nhóm", @"Đăng lên nhóm", @"Chia sẻ lên nhóm", @"Add groups", @"Select groups" ]; }
static NSArray<NSString *> *SaveTitles(void)   { return @[ @"Lưu", @"Xong", @"Save", @"Done" ]; }
static NSArray<NSString *> *RowMarkers(void)   { return @[ @"Lần truy cập gần nhất", @"Truy cập gần nhất", @"Lần truy cập", @"Hoạt động gần nhất", @"Last visited" ]; }
static NSArray<NSString *> *RowMarkers2(void)  { return @[ @"thành viên", @"members", @"Nhóm Công khai", @"Nhóm Riêng tư", @"Public group", @"Private group" ]; }   // dự phòng
// ====================

// --- Ép Facebook dựng cây accessibility (nhãn chữ cho từng ô). FB chỉ dựng khi nghĩ VoiceOver đang bật.
%group FBOnly
// Tiết kiệm pin (cài đặt fbmSaveBattery): chỉ giả VoiceOver khi đang soạn bài / dùng cây đũa / lượt đăng.
static BOOL gVOOn = YES;
static CFAbsoluteTime gVOUntil = 0;
static BOOL VOSaveMode(void) {
    static BOOL save = NO; static CFAbsoluteTime at = 0;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - at > 5) { at = now; save = [Pref(@"fbmSaveBattery", @NO) boolValue]; }
    return save;
}
static void VOKeepAlive(void) {
    gVOUntil = CFAbsoluteTimeGetCurrent() + 60;
    if (gVOOn) return;
    gVOOn = YES;
    [[NSNotificationCenter defaultCenter] postNotificationName:UIAccessibilityVoiceOverStatusDidChangeNotification object:nil];
}
%hookf(BOOL, UIAccessibilityIsVoiceOverRunning) { return !VOSaveMode() || gVOOn; }
%end

static void EnableAutomationAX(void) {
    void *h = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW);
    if (!h) return;
    void (*setAuto)(int) = (void (*)(int))dlsym(h, "_AXSSetAutomationEnabled");
    if (setAuto) setAuto(1);
    void (*setApp)(int) = (void (*)(int))dlsym(h, "_AXSApplicationAccessibilitySetEnabled");
    if (setApp) setApp(1);
}

// --- Dòng trạng thái để dò lỗi
static void ShowBar(NSString *msg, BOOL force);
static void Debug(NSString *msg) { ShowBar(msg, NO); }
static void Toast(NSString *msg) { ShowBar(msg, NO); }     // bước tự dán: chỉ hiện khi bật "Hiện chữ trạng thái" (Cài đặt CopyHTPN › Facebook)
static void ToastErr(NSString *msg) { ShowBar(msg, YES); } // lỗi: luôn hiện
static void ShowBar(NSString *msg, BOOL force) {
    NSLog(@"[FBMagic] %@", msg);
    if (!kShowDebug && !force) return;
    static UILabel *lbl;
    static UIWindow *w;
    if (!w) {
        UIWindowScene *scene = nil;
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
            if ([s isKindOfClass:[UIWindowScene class]]) { scene = (UIWindowScene *)s; break; }
        if (!scene) return;
        w = [[UIWindow alloc] initWithWindowScene:scene];
        w.frame = CGRectMake(8, 60, scene.coordinateSpace.bounds.size.width - 16, 22);
        w.windowLevel = UIWindowLevelAlert + 100;
        w.userInteractionEnabled = NO;
        w.backgroundColor = UIColor.clearColor;
        w.hidden = NO;
        lbl = [[UILabel alloc] initWithFrame:w.bounds];
        lbl.font = [UIFont boldSystemFontOfSize:11];
        lbl.textColor = UIColor.whiteColor;
        lbl.backgroundColor = [UIColor colorWithRed:0.1 green:0.4 blue:0.9 alpha:0.85];
        lbl.textAlignment = NSTextAlignmentCenter;
        lbl.layer.cornerRadius = 6;
        lbl.clipsToBounds = YES;
        [w addSubview:lbl];
    }
    lbl.text = [@"FBMagic: " stringByAppendingString:msg];
    w.hidden = NO;
    static NSUInteger gen = 0;
    NSUInteger my = ++gen;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (my == gen) w.hidden = YES;               // tự ẩn sau 4 giây
    });
}

static NSString *Norm(NSString *s) {
    if (!s) return @"";
    NSString *t = [s stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch
                                         locale:[NSLocale localeWithLocaleIdentifier:@"vi_VN"]];
    return [t stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
}

static void Walk(id node, NSMutableArray *out, int depth) {
    if (!node || depth > 80) return;
    [out addObject:node];
    if ([node isKindOfClass:[UIView class]]) {
        UIView *v = node;
        if (v.hidden || v.alpha < 0.01) return;
        for (UIView *sub in v.subviews) Walk(sub, out, depth + 1);
    }
    NSArray *ax = nil;
    @try { ax = [node accessibilityElements]; } @catch (__unused id e) {}
    for (id el in ax) if (![el isKindOfClass:[UIView class]]) Walk(el, out, depth + 1);
}

static NSString *Label(id el) {
    NSString *l = nil;
    @try { l = [el accessibilityLabel]; } @catch (__unused id e) {}
    if (!l.length && [el isKindOfClass:[UILabel class]]) l = ((UILabel *)el).text;
    if (!l.length && [el respondsToSelector:@selector(attributedText)]) {
        @try { l = [[el attributedText] string]; } @catch (__unused id e) {}
    }
    return l ?: @"";
}

static CGRect AXFrame(id el) {
    CGRect f = CGRectZero;
    @try { f = [el accessibilityFrame]; } @catch (__unused id e) {}
    if (CGRectIsEmpty(f) && [el isKindOfClass:[UIView class]]) {
        UIView *v = el;
        f = [v convertRect:v.bounds toView:nil];
    }
    return f;
}

static BOOL IsChecked(id el) {
    UIAccessibilityTraits t = 0;
    @try { t = [el accessibilityTraits]; } @catch (__unused id e) {}
    NSString *val = nil;
    @try { val = [el accessibilityValue]; } @catch (__unused id e) {}
    return (t & UIAccessibilityTraitSelected) || [Norm(val) isEqualToString:@"1"] ||
           [Norm(val) containsString:Norm(@"đã chọn")];
}

// Gọi thẳng các target của gesture tap (ComponentKit dùng tap gesture thay vì UIButton)
static BOOL FireTapGestures(UIView *v) {
    BOOL fired = NO;
    for (UIGestureRecognizer *gr in v.gestureRecognizers) {
        if (![gr isKindOfClass:[UITapGestureRecognizer class]] || !gr.enabled) continue;
        NSArray *targets = nil;
        @try { targets = [gr valueForKey:@"_targets"]; } @catch (__unused id e) {}
        for (id t in targets) {
            Ivar ti = class_getInstanceVariable([t class], "_target");
            Ivar ai = class_getInstanceVariable([t class], "_action");
            if (!ti || !ai) continue;
            id target = object_getIvar(t, ti);
            SEL action = *(SEL *)((uint8_t *)(__bridge void *)t + ivar_getOffset(ai));
            if (!target || !action) continue;
            ((void (*)(id, SEL, id))objc_msgSend)(target, action, gr);
            fired = YES;
        }
    }
    return fired;
}

// Bấm vào ô: thử accessibilityActivate, nếu không được thì hit-test tại vị trí ô vuông và bấm view ở đó
static BOOL TapAt(UIWindow *win, CGPoint p) {
    UIView *v = [win hitTest:p withEvent:nil];
    for (; v && v != win; v = v.superview) {
        if ([v isKindOfClass:[UIControl class]] && ((UIControl *)v).enabled) {
            [(UIControl *)v sendActionsForControlEvents:UIControlEventTouchUpInside];
            return YES;
        }
        if (FireTapGestures(v)) return YES;
    }
    return NO;
}

static BOOL Tap(id el, UIWindow *win, BOOL isRow) {
    BOOL ok = NO;
    @try { ok = [el accessibilityActivate]; } @catch (__unused id e) {}
    if (ok) return YES;
    CGRect f = AXFrame(el);
    if (CGRectIsEmpty(f)) return NO;
    if (isRow && TapAt(win, CGPointMake(CGRectGetMaxX(win.bounds) - 40, CGRectGetMidY(f)))) return YES; // ô vuông bên phải
    return TapAt(win, CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f)));
}

static UIWindow *KeyWindow(void) {
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) if (w.isKeyWindow) return w;
    }
    return nil;
}

// ===== Quy trình tích: mỗi bước quét lại màn hình rồi mới bấm 1 ô =====
// (sau mỗi lần tích FB chèn thêm hàng "Chia sẻ lên" làm danh sách bị đẩy xuống,
//  nên không được dùng vị trí cũ)

static BOOL gRunning = NO, gDone = NO;
static NSMutableArray<NSString *> *gSeen;     // tên nhóm theo thứ tự trong danh sách
static NSMutableSet<NSString *> *gTapped;
static int gScrolls = 0;
static NSMutableDictionary<NSString *, NSNumber *> *gRetry;   // số lần tích lại từng nhóm

static int Limit(void) { return kPickFirstN > 0 ? MIN(kPickFirstN, 10) : 10; }

// Trả về các dòng nhóm đang hiện: [{name, el, f}] xếp từ trên xuống
static NSArray<NSDictionary *> *ScanRowsWith(UIWindow *win, NSArray<NSString *> *markers);
static NSArray<NSDictionary *> *ScanRows(UIWindow *win) {
    NSArray *r = ScanRowsWith(win, RowMarkers());
    return r.count ? r : ScanRowsWith(win, RowMarkers2());
}
static NSArray<NSDictionary *> *ScanRowsWith(UIWindow *win, NSArray<NSString *> *markers) {
    NSMutableArray *all = [NSMutableArray array];
    Walk(win, all, 0);
    NSMutableArray *rows = [NSMutableArray array];
    for (id el in all) {
        NSString *raw = Label(el);
        if (raw.length > 400) continue;
        NSRange m = NSMakeRange(NSNotFound, 0);
        for (NSString *mk in markers) {
            m = [raw rangeOfString:mk options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch];
            if (m.location != NSNotFound) break;
        }
        if (m.location == NSNotFound) continue;
        NSCharacterSet *trim = [NSCharacterSet characterSetWithCharactersInString:@" ,.·\n"];
        // Khóa nhận diện = tên GIỮ NGUYÊN hoa/thường + dòng "lần truy cập", vì có nhóm trùng tên
        // chỉ khác hoa/thường (vd "Thuê và Cho Thuê Nhà Hà Đông" / "Thuê và cho thuê nhà Hà Đông")
        NSString *title = [[raw substringToIndex:m.location] stringByTrimmingCharactersInSet:trim];
        NSString *sub = [raw substringFromIndex:m.location];
        NSRange cut = [sub rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@",\n"]];
        if (cut.location != NSNotFound) sub = [sub substringToIndex:cut.location];
        if (!title.length) continue;
        NSString *name = [NSString stringWithFormat:@"%@|%@", title, sub];
        CGRect f = AXFrame(el);
        // chỉ lấy dòng nằm trọn trong vùng nhìn thấy, phía trên nút Lưu
        if (CGRectIsEmpty(f) || f.origin.y < 80 || CGRectGetMaxY(f) > win.bounds.size.height - 110) continue;
        BOOL merged = NO;
        for (NSMutableDictionary *r in rows) {
            if (fabs(CGRectGetMidY([r[@"f"] CGRectValue]) - CGRectGetMidY(f)) < 20) {
                CGRect rf = [r[@"f"] CGRectValue];
                if (f.size.width * f.size.height > rf.size.width * rf.size.height) {
                    r[@"el"] = el; r[@"f"] = [NSValue valueWithCGRect:f]; r[@"name"] = name;
                }
                merged = YES; break;
            }
        }
        if (!merged) [rows addObject:[@{@"el": el, @"f": [NSValue valueWithCGRect:f], @"name": name} mutableCopy]];
    }
    [rows sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        CGFloat ya = [a[@"f"] CGRectValue].origin.y, yb = [b[@"f"] CGRectValue].origin.y;
        return ya < yb ? NSOrderedAscending : (ya > yb ? NSOrderedDescending : NSOrderedSame);
    }];
    NSCountedSet *cnt = [NSCountedSet set];
    for (NSMutableDictionary *r in rows) {
        NSString *k = r[@"name"];
        [cnt addObject:k];
        if ([cnt countForObject:k] > 1) r[@"name"] = [NSString stringWithFormat:@"%@#%lu", k, (unsigned long)[cnt countForObject:k]];
    }
    return rows;
}

static BOOL Wanted(NSString *name) {
    if (kPickFirstN > 0) {
        NSUInteger i = [gSeen indexOfObject:name];
        return i != NSNotFound && i < (NSUInteger)Limit();
    }
    for (NSString *g in GroupList()) if ([Norm(name) containsString:Norm(g)]) return YES;
    return NO;
}

static UIScrollView *ScrollerFor(UIWindow *win, CGRect rowFrame) {
    UIView *v = [win hitTest:CGPointMake(CGRectGetMidX(rowFrame), CGRectGetMidY(rowFrame)) withEvent:nil];
    for (; v; v = v.superview)
        if ([v isKindOfClass:[UIScrollView class]] && ((UIScrollView *)v).scrollEnabled) return (UIScrollView *)v;
    return nil;
}

static void Finish(void);
static void BatchSaved(void);       // lượt đăng nhiều bài: đã tích nhóm + Lưu xong

static void Step(void) {
    UIWindow *win = KeyWindow();
    NSArray *rows = win ? ScanRows(win) : @[];

    for (NSDictionary *r in rows) if (![gSeen containsObject:r[@"name"]]) [gSeen addObject:r[@"name"]];

    // Kiểm tra lại nhóm vừa tích: FB hay dựng lại danh sách ngay sau lần tích đầu (chèn hàng "Chia sẻ lên"),
    // cú bấm rơi vào lúc đang dựng thì bị mất -> nhóm đó chưa được tích thì bấm lại (tối đa 2 lần)
    BOOL canDetect = NO;
    for (NSDictionary *r in rows) if ([gTapped containsObject:r[@"name"]] && IsChecked(r[@"el"])) { canDetect = YES; break; }
    if (canDetect) {
        for (NSDictionary *r in rows) {
            NSString *name = r[@"name"];
            if (![gTapped containsObject:name] || IsChecked(r[@"el"])) continue;
            int tries = [gRetry[name] intValue];
            if (tries >= 2) continue;
            gRetry[name] = @(tries + 1);
            Tap(r[@"el"], win, YES);
            Debug([NSString stringWithFormat:@"tích lại nhóm bị sót (%d)", tries + 1]);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ Step(); });
            return;
        }
    }

    if ((int)gTapped.count < Limit()) {
        for (NSDictionary *r in rows) {
            NSString *name = r[@"name"];
            if ([gTapped containsObject:name] || !Wanted(name)) continue;
            [gTapped addObject:name];
            if (!IsChecked(r[@"el"])) Tap(r[@"el"], win, YES);
            Debug([NSString stringWithFormat:@"đang tích %lu/%d", (unsigned long)gTapped.count, Limit()]);
            // lần tích đầu FB dựng lại cả danh sách: chờ lâu hơn cho xong rồi mới bấm tiếp
            double wait = gTapped.count == 1 ? 0.9 : 0.5;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ Step(); });
            return;
        }
    }

    // Hết dòng cần tích trên màn hình -> cuộn xuống tìm thêm
    if ((int)gTapped.count < Limit() && rows.count && gScrolls < 6) {
        UIScrollView *sv = ScrollerFor(win, [rows.lastObject[@"f"] CGRectValue]);
        if (sv) {
            CGFloat maxY = MAX(0, sv.contentSize.height - sv.bounds.size.height + sv.adjustedContentInset.bottom);
            CGFloat y = MIN(maxY, sv.contentOffset.y + sv.bounds.size.height * 0.5);
            if (y > sv.contentOffset.y + 1) {
                gScrolls++;
                [sv setContentOffset:CGPointMake(sv.contentOffset.x, y) animated:NO];
                Debug(@"cuộn xuống tìm thêm nhóm");
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ Step(); });
                return;
            }
        }
    }
    Finish();
}

// Nhật ký (MVFBPicker ghi lúc chọn căn): thêm tên các nhóm vừa tích vào lượt gần nhất
static void LogGroups(void) {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    NSMutableArray *log = [[ud arrayForKey:@"FBMagicLog"] mutableCopy];
    NSMutableDictionary *last = [log.lastObject mutableCopy];
    if (!last || [(NSDate *)last[@"date"] timeIntervalSinceNow] < -180 || [last[@"groups"] count]) return;
    NSMutableArray *names = [NSMutableArray array];
    for (NSString *k in gSeen) {
        if (![gTapped containsObject:k]) continue;
        NSString *t = [k componentsSeparatedByString:@"|"].firstObject;
        [names addObject:t.length ? t : k];
    }
    last[@"groups"] = names;
    log[log.count - 1] = last;
    [ud setObject:log forKey:@"FBMagicLog"];
}

static void Finish(void) {
    int picked = (int)gTapped.count;
    LogGroups();
    if (!kAutoSave || picked == 0) {
        Debug([NSString stringWithFormat:@"đã tích %d nhóm", picked]);
        gRunning = NO; BatchSaved(); return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIWindow *w = KeyWindow();
        NSMutableArray *all = [NSMutableArray array];
        Walk(w, all, 0);
        BOOL ok = NO, found = NO;
        for (NSString *s in SaveTitles()) {
            NSString *save = Norm(s);
            for (id el in all) if ([Norm(Label(el)) isEqualToString:save]) { found = YES; ok = Tap(el, w, NO); break; }
            if (found) break;
        }
        Debug(found ? [NSString stringWithFormat:@"đã tích %d nhóm, Lưu: %@", picked, ok ? @"OK" : @"lỗi"]
                    : [NSString stringWithFormat:@"đã tích %d nhóm, không thấy nút Lưu", picked]);
        gRunning = NO;
        BatchSaved();
    });
}

static void Tick(void) {
    if (gRunning) return;
    UIWindow *win = KeyWindow();
    if (!win) return;
    NSMutableArray *all = [NSMutableArray array];
    Walk(win, all, 0);
    BOOL onScreen = NO;
    NSMutableSet *titles = [NSMutableSet set];
    for (NSString *t in ScreenTitles()) [titles addObject:Norm(t)];
    for (id el in all) if ([titles containsObject:Norm(Label(el))]) { onScreen = YES; break; }
    if (!onScreen) { gDone = NO; return; }
    if (gDone) return;
    if (!ScanRows(win).count) return;          // danh sách chưa dựng xong
    gDone = YES; gRunning = YES;
    gSeen = [NSMutableArray array];
    gTapped = [NSMutableSet set];
    gRetry = [NSMutableDictionary dictionary];
    gScrolls = 0;
    Debug(@"bắt đầu tích");
    Step();
}

// ===== Chỉ chạy khi có màn hình mới bật lên, không quét ngầm liên tục =====
static NSTimer *gTimer;
static CFAbsoluteTime gWatchUntil = 0;

static void StopWatch(void) { [gTimer invalidate]; gTimer = nil; }

// Quét dày trong ~4 giây sau khi có màn mới hiện ra, rồi tự tắt
static void StartWatch(void) {
    gWatchUntil = CFAbsoluteTimeGetCurrent() + 6.0;
    if (gTimer) return;
    gTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(__unused NSTimer *t) {
        if (gRunning) return;                       // đang tích thì để Step tự chạy
        if (CFAbsoluteTimeGetCurrent() > gWatchUntil) { StopWatch(); return; }
        Tick();
        if (gRunning) StopWatch();                   // đã thấy màn Thêm nhóm -> dừng quét
    }];
}

// Dấu hiệu cố định của màn "Thêm nhóm": ô tìm kiếm có chữ mờ "Tìm kiếm nhóm".
// Khi ô này xuất hiện trên màn hình thì mới bắt đầu dò.
static BOOL IsGroupSearch(UITextField *tf) {
    NSString *ph = tf.placeholder ?: tf.attributedPlaceholder.string;
    if (!ph.length) { @try { ph = tf.accessibilityLabel; } @catch (__unused id e) {} }
    if (!ph.length) return NO;
    NSString *n = Norm(ph);
    for (NSString *h in @[ @"Tìm kiếm nhóm", @"Tìm nhóm", @"Search groups", @"Search for groups" ]) if ([n containsString:Norm(h)]) return YES;
    return NO;
}

static void CheckField(UITextField *tf) {
    if (!tf.window || !IsGroupSearch(tf)) return;
    Debug(@"thấy màn Thêm nhóm");
    gDone = NO;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ StartWatch(); });
}

%group FBOnly2
%hook UITextField
- (void)didMoveToWindow {
    %orig;
    CheckField(self);
}
- (void)setPlaceholder:(NSString *)p {
    %orig;
    CheckField(self);
}
- (void)setAttributedPlaceholder:(NSAttributedString *)p {
    %orig;
    CheckField(self);
}
%end

%hook UIViewController
// Màn soạn bài / chọn nhóm của Facebook sắp dựng: bật giả VoiceOver TRƯỚC khi nó vẽ (chế độ tiết kiệm pin)
- (instancetype)initWithNibName:(NSString *)n bundle:(NSBundle *)b {
    if (VOSaveMode()) {
        NSString *c = NSStringFromClass(object_getClass(self)).lowercaseString;
        if ([c containsString:@"compos"] || [c containsString:@"publish"] || [c containsString:@"groupselect"] || [c containsString:@"multigroup"]) {
            VOKeepAlive();
            Debug([@"màn: " stringByAppendingString:NSStringFromClass(object_getClass(self))]);
        }
    }
    return %orig;
}
- (void)dismissViewControllerAnimated:(BOOL)flag completion:(void (^)(void))completion {
    %orig;
    gDone = NO;                                      // đóng màn -> lần mở sau lại tích
}
%end
%end

// ============================================================================
// Nút nổi "FB": chọn tin từ CopyHTPN -> dán -> tự mở "Thêm nhóm"
// ============================================================================

// Nút / ô để mở màn "Thêm nhóm" trong màn soạn bài (so khớp không dấu, chứa là được)
static NSArray<NSString *> *OpenGroupLabels(void) {
    return @[ @"Thêm nhóm", @"nhóm khác", @"Chia sẻ lên nhóm", @"Đăng lên nhóm khác", @"Chọn nhóm" ];
}

static UIWindow *gFabWindow;
static CFAbsoluteTime gArmedUntil = 0;
static NSUInteger gPasteGen = 0;

static void OpenGroups(int attempt);

@interface FBMagicFab : NSObject
@end

// Cửa sổ chứa cây đũa không bao giờ "giành" bàn phím / quyền chính của Facebook
@interface FBMagicFabWindow : UIWindow
@end
@implementation FBMagicFabWindow
- (BOOL)canBecomeKeyWindow { return NO; }
@end

// Kéo cây đũa để đổi chỗ. Lưu vị trí: x và khoảng cách so với mép trên bàn phím.
static CGRect gLastKB;
static NSString *const kFabPosKey = @"FBMagicFabPos";

@implementation FBMagicFab
+ (void)pan:(UIPanGestureRecognizer *)g {
    UIWindow *w = g.view.window;
    CGRect screen = w.windowScene.coordinateSpace.bounds;
    // vị trí ngón tay trên màn hình (cửa sổ đang di chuyển nên không dùng toạ độ trong cửa sổ)
    CGPoint c = [w convertPoint:[g locationInView:w] toCoordinateSpace:w.windowScene.coordinateSpace];
    c.x = MIN(MAX(c.x, 26), screen.size.width - 26);
    c.y = MIN(MAX(c.y, 60), (gLastKB.size.height > 0 ? gLastKB.origin.y : screen.size.height) - 26);
    w.center = c;
    if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        [NSUserDefaults.standardUserDefaults setObject:@{ @"x": @(c.x), @"dy": @(c.y - gLastKB.origin.y) } forKey:kFabPosKey];
    }
}
// Giữ cây đũa: lượt đăng nhiều bài (CopyHTPN · MVFBBatch)
+ (void)longPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    if (!NSClassFromString(@"MVFBBatch")) { ToastErr(@"cần CopyHTPN bản có Đăng liền nhiều bài"); return; }
    [[NSNotificationCenter defaultCenter] postNotificationName:@"MVFBBatchRequest" object:nil];
}

// Chẩn đoán: chép tên màn, ô nhập, nhãn chữ trên màn hình vào bộ nhớ tạm để gửi cho người sửa
+ (void)diag:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    VOKeepAlive();
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIWindow *win = KeyWindow();
        NSMutableString *o = [NSMutableString stringWithFormat:@"FBMagic chẩn đoán · FB %@\n",
            [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"?"];
        UIViewController *vc = win.rootViewController;
        while (vc) {
            [o appendFormat:@"VC: %@\n", NSStringFromClass(vc.class)];
            UIViewController *n = vc.presentedViewController;
            if (!n && [vc isKindOfClass:UINavigationController.class]) n = ((UINavigationController *)vc).topViewController;
            if (!n && [vc isKindOfClass:UITabBarController.class]) n = ((UITabBarController *)vc).selectedViewController;
            if (n == vc) break;
            vc = n;
        }
        NSMutableArray *all = [NSMutableArray array];
        if (win) Walk(win, all, 0);
        NSMutableSet *seen = [NSMutableSet set];
        int n = 0;
        for (id el in all) {
            if ([el isKindOfClass:UITextField.class]) {
                UITextField *tf = el;
                [o appendFormat:@"[ô nhập %@] %@\n", NSStringFromClass(tf.class), tf.placeholder ?: tf.attributedPlaceholder.string ?: @""];
                continue;
            }
            NSString *l = [Label(el) stringByReplacingOccurrencesOfString:@"\n" withString:@" ⏎ "];
            if (!l.length || [seen containsObject:l]) continue;
            [seen addObject:l];
            if (l.length > 140) l = [[l substringToIndex:140] stringByAppendingString:@"…"];
            UIAccessibilityTraits t = 0;
            @try { t = [el accessibilityTraits]; } @catch (__unused id e) {}
            CGRect f = AXFrame(el);
            [o appendFormat:@"%@%@ y%.0f · %@\n", (t & UIAccessibilityTraitButton) ? @"🔘" : @"", (t & UIAccessibilityTraitSelected) || IsChecked(el) ? @"✅" : @"",
                f.origin.y, l];
            if (++n >= 160) break;
        }
        UIPasteboard.generalPasteboard.string = o;
        ToastErr([NSString stringWithFormat:@"đã chép chẩn đoán (%d dòng) — dán gửi Claude", n]);
    });
}

+ (void)tap {
    VOKeepAlive();
    [[UIImpactFeedbackGenerator new] impactOccurred];
    if (!NSClassFromString(@"MVFBPicker")) { ToastErr(@"chưa cài CopyHTPN bản có FBMagic"); return; }
    [[NSNotificationCenter defaultCenter] postNotificationName:@"MVFBPickRequest" object:nil];
}
@end

static void ShowFab(CGRect kb) {
    UIWindowScene *scene = nil;                                   // ưu tiên cảnh đang hiện trên màn hình
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        if (!scene || s.activationState == UISceneActivationStateForegroundActive) scene = (UIWindowScene *)s;
        if (s.activationState == UISceneActivationStateForegroundActive) break;
    }
    if (!scene) return;
    if (gFabWindow && gFabWindow.windowScene != scene) { gFabWindow.hidden = YES; gFabWindow = nil; }   // cửa sổ cũ mất cảnh -> tạo lại
    if (!gFabWindow) {
        gFabWindow = [[FBMagicFabWindow alloc] initWithWindowScene:scene];
        gFabWindow.windowLevel = UIWindowLevelAlert - 1;
        gFabWindow.backgroundColor = UIColor.clearColor;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.frame = CGRectMake(0, 0, 44, 44);
        b.backgroundColor = [UIColor colorWithRed:0.1 green:0.4 blue:0.95 alpha:0.92];
        b.layer.cornerRadius = 22;
        b.layer.shadowOpacity = 0.3; b.layer.shadowRadius = 4; b.layer.shadowOffset = CGSizeMake(0, 2);
        [b setImage:[UIImage systemImageNamed:@"wand.and.stars"] forState:UIControlStateNormal];
        b.tintColor = UIColor.whiteColor;
        [b addTarget:[FBMagicFab class] action:@selector(tap) forControlEvents:UIControlEventTouchUpInside];
        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:[FBMagicFab class] action:@selector(longPress:)];
        lp.minimumPressDuration = 0.6;
        [b addGestureRecognizer:lp];
        [b addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:[FBMagicFab class] action:@selector(pan:)]];
        UITapGestureRecognizer *two = [[UITapGestureRecognizer alloc] initWithTarget:[FBMagicFab class] action:@selector(diag:)];
        two.numberOfTouchesRequired = 2;                 // chạm 2 ngón vào cây đũa: chép chẩn đoán màn hình
        [b addGestureRecognizer:two];
        gFabWindow.rootViewController = [UIViewController new];
        gFabWindow.rootViewController.view.backgroundColor = UIColor.clearColor;
        [gFabWindow.rootViewController.view addSubview:b];
    }
    gLastKB = kb;
    CGFloat W = scene.coordinateSpace.bounds.size.width;
    NSDictionary *pos = [NSUserDefaults.standardUserDefaults dictionaryForKey:kFabPosKey];
    CGPoint c = pos ? CGPointMake([pos[@"x"] doubleValue], kb.origin.y + [pos[@"dy"] doubleValue])
                    : CGPointMake(W - 34, kb.origin.y - 32);
    c.x = MIN(MAX(c.x, 26), W - 26);
    c.y = MIN(MAX(c.y, 60), kb.origin.y - 26);
    gFabWindow.frame = CGRectMake(c.x - 22, c.y - 22, 44, 44);
    gFabWindow.hidden = NO;
}

static void HideFab(void) { gFabWindow.hidden = YES; }

static id FindLabel(NSArray *all, NSArray<NSString *> *wants, BOOL exact) {
    for (id el in all) {
        NSString *n = Norm(Label(el));
        if (!n.length || n.length > 80) continue;
        for (NSString *w in wants) {
            NSString *nw = Norm(w);
            if (exact ? [n isEqualToString:nw] : [n containsString:nw]) return el;
        }
    }
    return nil;
}

static void OpenGroups(int attempt) {
    UIWindow *win = KeyWindow();
    if (!win) return;
    NSMutableArray *all = [NSMutableArray array];
    Walk(win, all, 0);

    // Đang ở màn "Thêm văn bản" -> bấm Xong để về màn soạn bài
    if (FindLabel(all, @[ @"Thêm văn bản" ], YES)) {
        id done = FindLabel(all, @[ @"Xong" ], YES);
        if (done && attempt < 6) {
            Tap(done, win, NO);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ OpenGroups(attempt + 1); });
            return;
        }
    }
    id btn = FindLabel(all, OpenGroupLabels(), NO);
    if (btn && Tap(btn, win, NO)) {
        Toast(@"đã dán, đang mở Thêm nhóm");
        gDone = NO;                                   // không chờ ô tìm kiếm: tự quét màn Thêm nhóm luôn
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ StartWatch(); });
        return;
    }
    if (attempt < 4) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ OpenGroups(attempt + 1); });
        return;
    }
    ToastErr(@"đã dán, nhưng không thấy nút mở Thêm nhóm");
}

// Sau lần dán cuối 3 giây (chữ rồi ảnh) mới mở Thêm nhóm
static void SchedulePasteSettled(double delay) {
    NSUInteger my = ++gPasteGen;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (my != gPasteGen || CFAbsoluteTimeGetCurrent() > gArmedUntil) return;
        gArmedUntil = 0;
        OpenGroups(0);
    });
}

static void OnPicked(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        gArmedUntil = CFAbsoluteTimeGetCurrent() + 30;
        Toast(@"đang dán tin…");
        SchedulePasteSettled(kPasteDelay + 4.5);      // tin chỉ có chữ: không có tín hiệu dán ảnh
    });
}

static void OnPasted(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (CFAbsoluteTimeGetCurrent() > gArmedUntil) return;   // dán bình thường, không phải từ nút FBMagic
        SchedulePasteSettled(kPasteDelay);
    });
}

// ---- Kiểm tra thật: có ô nhập chữ đang được chọn (bàn phím đang dùng) không ----
static CGRect gKBFrame;
static __weak UIResponder *gFirstResponder;
static NSUInteger gFabCheckGen = 0;

@interface UIResponder (FBMagicFR)
- (void)fbm_findFR:(id)sender;
@end
@implementation UIResponder (FBMagicFR)
- (void)fbm_findFR:(id)sender { gFirstResponder = self; }
@end

static void FabCheck(void) {
    gFirstResponder = nil;
    [[UIApplication sharedApplication] sendAction:@selector(fbm_findFR:) to:nil from:nil forEvent:nil];
    UIResponder *fr = gFirstResponder;
    BOOL typing = fr && [fr conformsToProtocol:@protocol(UITextInput)] &&
                  (![fr isKindOfClass:UIView.class] || ((UIView *)fr).window != gFabWindow);
    if (typing) VOKeepAlive();                                      // đang gõ: có thể đang soạn bài
    if (typing && gKBFrame.size.height > 100 && kFabEnabled) ShowFab(gKBFrame);
    else HideFab();
}

static void ScheduleFabCheck(void) {
    NSUInteger my = ++gFabCheckGen;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (my == gFabCheckGen) FabCheck();
    });
}

static void SetupFab(void) {
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    // Không tin vào từng thông báo bàn phím (Facebook có thể báo "ẩn" của màn cũ sau "hiện" của màn mới).
    // Mỗi khi có thay đổi, chờ 0,4 giây rồi kiểm tra trạng thái thật: đang có ô nhập chữ được chọn không.
    void (^update)(NSNotification *) = ^(NSNotification *n) {
        NSValue *v = n.userInfo[UIKeyboardFrameEndUserInfoKey];
        if (v) {
            CGRect kb = v.CGRectValue;
            if (kb.size.height > 100 && kb.origin.y < UIScreen.mainScreen.bounds.size.height - 50) gKBFrame = kb;
        }
        ScheduleFabCheck();
    };
    for (NSString *name in @[ UIKeyboardWillShowNotification, UIKeyboardDidShowNotification,
                              UIKeyboardWillChangeFrameNotification, UIKeyboardDidChangeFrameNotification,
                              UIKeyboardWillHideNotification, UIKeyboardDidHideNotification,
                              UITextViewTextDidBeginEditingNotification, UITextFieldTextDidBeginEditingNotification,
                              UITextViewTextDidEndEditingNotification, UITextFieldTextDidEndEditingNotification,
                              UIWindowDidBecomeKeyNotification, UIApplicationDidBecomeActiveNotification ])
        [nc addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:update];
    CFNotificationCenterRef dc = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterAddObserver(dc, NULL, OnPicked, CFSTR("com.htpn.fbmagic/picked"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(dc, NULL, OnPasted, CFSTR("com.htpn.copyhtpn/paste"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
}

// ============================================================================
// Đăng liền nhiều bài: mở ô viết bài -> CopyHTPN dán căn -> tích nhóm + Lưu -> CHỜ BẠN BẤM ĐĂNG
// -> nghỉ ngẫu nhiên -> căn tiếp. Tweak không bao giờ tự bấm Đăng.
// ============================================================================
typedef NS_ENUM(NSInteger, FBMBatchStep) { BIdle, BOpening, BPasting, BWaitPost, BResting };
static FBMBatchStep gB = BIdle;
static NSInteger gBIdx = 0, gBTotal = 0, gBPosted = 0;
static NSString *gBTitle, *gBNext;
static NSTimer *gBTimer;
static NSUInteger gBGen = 0;
static UIWindow *gBWin;
static UILabel *gBLabel;
static UIStackView *gBButtons;
static void BatchBegin(void);

@interface FBMBatchUI : NSObject
@end
@implementation FBMBatchUI
static void BatchSaved(void);
+ (void)go:(UIButton *)b {
    switch (b.tag) {
        case 1: [gBTimer invalidate]; gBTimer = nil;                                // Tiếp
            if (gB == BWaitPost) { gB = BResting; gBPosted++; [[NSNotificationCenter defaultCenter] postNotificationName:@"MVFBBatchPosted" object:nil]; }
            else if (gB == BResting) BatchBegin();
            else if (gB == BOpening) { gB = BPasting; [[NSNotificationCenter defaultCenter] postNotificationName:@"MVFBBatchPasteNext" object:nil]; }
            else if (gB == BPasting) BatchSaved();                                  // tích nhóm tay xong: chờ bạn bấm Đăng
            break;
        case 2: [gBTimer invalidate]; gBTimer = nil; gB = BResting;                 // Bỏ qua căn
            [[NSNotificationCenter defaultCenter] postNotificationName:@"MVFBBatchSkip" object:nil]; break;
        case 3: [gBTimer invalidate]; gBTimer = nil;                                // Dừng
            [[NSNotificationCenter defaultCenter] postNotificationName:@"MVFBBatchStop" object:nil]; break;
    }
}
@end

static UIButton *BatchBtn(NSString *t, NSInteger tag, UIColor *bg) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:[NSString stringWithFormat:@"  %@  ", t] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    [b.heightAnchor constraintEqualToConstant:32].active = YES;
    [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    b.backgroundColor = bg;
    b.layer.cornerRadius = 8;
    b.tag = tag;
    [b addTarget:[FBMBatchUI class] action:@selector(go:) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

// Thanh trên cùng: dòng trạng thái + nút (0 = Tiếp, 2 = Bỏ qua, 3 = Dừng)
static void BatchBar(NSString *msg, NSArray<NSNumber *> *buttons, NSString *nextTitle) {
    UIWindowScene *scene = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes)
        if ([sc isKindOfClass:UIWindowScene.class] && (!scene || sc.activationState == UISceneActivationStateForegroundActive)) scene = (UIWindowScene *)sc;
    if (!scene) return;
    if (gBWin && gBWin.windowScene != scene) { gBWin.hidden = YES; gBWin = nil; }
    if (!gBWin) {
        gBWin = [[FBMagicFabWindow alloc] initWithWindowScene:scene];
        gBWin.windowLevel = UIWindowLevelAlert + 50;
        gBWin.backgroundColor = UIColor.clearColor;
        UIViewController *root = [UIViewController new];
        root.view.backgroundColor = [UIColor colorWithRed:0.06 green:0.09 blue:0.16 alpha:0.95];
        root.view.layer.cornerRadius = 14;
        gBWin.rootViewController = root;
        gBLabel = [UILabel new];
        gBLabel.numberOfLines = 2;
        gBLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
        gBLabel.textColor = UIColor.whiteColor;
        gBButtons = [UIStackView new];
        gBButtons.spacing = 8;
        UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[gBLabel, gBButtons]];
        st.axis = UILayoutConstraintAxisVertical;
        st.spacing = 8;
        st.alignment = UIStackViewAlignmentLeading;
        st.translatesAutoresizingMaskIntoConstraints = NO;
        [root.view addSubview:st];
        [NSLayoutConstraint activateConstraints:@[
            [st.topAnchor constraintEqualToAnchor:root.view.topAnchor constant:10],
            [st.leadingAnchor constraintEqualToAnchor:root.view.leadingAnchor constant:12],
            [st.trailingAnchor constraintEqualToAnchor:root.view.trailingAnchor constant:-12] ]];
    }
    NSString *head = gBTotal ? [NSString stringWithFormat:@"FBMagic · Căn %ld/%ld", (long)MIN(gBIdx + 1, gBTotal), (long)gBTotal] : @"FBMagic";
    gBLabel.text = [NSString stringWithFormat:@"%@ · %@%@", head, msg, nextTitle.length ? [@"\nTiếp: " stringByAppendingString:nextTitle] : @""];
    for (UIView *v in gBButtons.arrangedSubviews) [v removeFromSuperview];
    for (NSNumber *n in buttons) {
        NSInteger k = n.integerValue;
        UIColor *bg = k == 3 ? [UIColor colorWithRed:0.6 green:0.11 blue:0.11 alpha:1] : k == 2 ? [UIColor colorWithWhite:0.3 alpha:1] : [UIColor colorWithRed:0.15 green:0.39 blue:0.92 alpha:1];
        NSString *t = k == 3 ? @"Dừng" : k == 2 ? @"Bỏ qua căn" : (gB == BWaitPost ? @"Đã đăng → Tiếp" : @"Tiếp ngay");
        [gBButtons addArrangedSubview:BatchBtn(t, k == 0 ? 1 : k, bg)];
    }
    CGFloat W = scene.coordinateSpace.bounds.size.width;
    CGFloat top = scene.statusBarManager.statusBarFrame.size.height + 4;
    gBWin.frame = CGRectMake(8, top, W - 16, buttons.count ? 92 : 56);
    gBWin.hidden = NO;
}

static void BatchHide(void) { gBWin.hidden = YES; }

// ô nhập chữ thật trong màn soạn (UITextView / ô tự vẽ của Facebook có UITextInput)
static UIView *FindEditable(UIView *v) {
    if (v.hidden || v.alpha < 0.05) return nil;
    if ([v conformsToProtocol:@protocol(UITextInput)] && v.canBecomeFirstResponder && v.bounds.size.height > 20) {
        BOOL ok = YES;
        if ([v isKindOfClass:UITextView.class]) ok = ((UITextView *)v).editable;
        if ([v isKindOfClass:UITextField.class]) ok = ((UITextField *)v).enabled && ![((UITextField *)v).placeholder containsString:@"Tìm"];
        if (ok) return v;
    }
    for (UIView *c in v.subviews) { UIView *r = FindEditable(c); if (r) return r; }
    return nil;
}
// chạm thật (hit-test) vào giữa phần tử: dùng khi accessibilityActivate không đặt được con trỏ
static void TapPoint(id el, UIWindow *win) {
    CGRect f = [el accessibilityFrame];
    if (CGRectIsEmpty(f)) return;
    CGPoint p = [win convertPoint:CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f)) fromWindow:nil];
    UIView *hit = [win hitTest:p withEvent:nil];
    for (UIView *x = hit; x; x = x.superview) {
        if ([x conformsToProtocol:@protocol(UITextInput)] && x.canBecomeFirstResponder) { [x becomeFirstResponder]; return; }
    }
    @try { [el accessibilityActivate]; } @catch (__unused id e) {}
}

// Tìm ô "viết bài" trên trang nhóm rồi chạm vào; đã có ô đang gõ thì dán luôn
static void BatchOpen(int attempt, NSUInteger gen) {
    if (gen != gBGen || gB != BOpening) return;
    UIWindow *win = KeyWindow();
    NSMutableArray *all = [NSMutableArray array];
    if (win) Walk(win, all, 0);
    gFirstResponder = nil;
    [[UIApplication sharedApplication] sendAction:@selector(fbm_findFR:) to:nil from:nil forEvent:nil];
    BOOL typing = gFirstResponder && [gFirstResponder conformsToProtocol:@protocol(UITextInput)];
    if (typing) {
        gB = BPasting;
        BatchBar(@"đang dán chữ + ảnh…", @[@2, @3], nil);
        [[NSNotificationCenter defaultCenter] postNotificationName:@"MVFBBatchPasteNext" object:nil];
        NSUInteger g2 = gBGen;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(70 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (g2 == gBGen && gB == BPasting) BatchBar(@"chưa tích được nhóm. Làm tay rồi bấm Tiếp", @[@0, @2, @3], nil);
        });
        return;
    }
    // Màn soạn bài đã mở (có "Thêm nhóm" / nút "Đăng") mà ô nội dung chưa nhận bàn phím: đặt con trỏ vào ô
    BOOL composer = FindLabel(all, @[ @"Thêm nhóm" ], NO) || FindLabel(all, @[ @"Đăng" ], YES);
    if (composer && win) {
        UIView *tv = FindEditable(win);
        if (tv) { [tv becomeFirstResponder]; }
        else {
            id ph = FindLabel(all, @[ @"Tạo bài viết công khai", @"Bạn đang nghĩ gì", @"Bạn viết gì đi", @"Viết gì đó" ], NO);
            if (ph) TapPoint(ph, win);
        }
    } else if (attempt < 8) {
        id entry = FindLabel(all, @[ @"Bạn viết gì đi", @"Viết gì đó", @"Tạo bài viết công khai", @"Bạn đang nghĩ gì" ], NO);
        if (entry) Tap(entry, win, NO);
    }
    // không bỏ cuộc: bạn chạm tay vào ô nội dung lúc nào thì dán lúc đó (tối đa ~3 phút)
    if (attempt >= 180) { BatchBar(@"chờ lâu quá. Mở ô viết bài, chạm vào ô nội dung rồi bấm Tiếp", @[@0, @2, @3], nil); return; }
    BatchBar(attempt < 6 ? @"đang mở ô viết bài…" : @"chạm vào ô nội dung để FBMagic dán", @[@2, @3], nil);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ BatchOpen(attempt + 1, gen); });
}

static void BatchBegin(void) {
    VOKeepAlive();
    [gBTimer invalidate]; gBTimer = nil;
    gB = BOpening;
    BatchOpen(0, ++gBGen);
}

// Đã tích nhóm + Lưu: chờ bạn bấm Đăng. Màn soạn (có nút "Đăng") đóng lại = đã đăng.
static void BatchSaved(void) {
    if (gB != BPasting) return;
    gB = BWaitPost;
    BatchBar(@"đã dán + tích nhóm → xem lại rồi BẤM ĐĂNG", @[@0, @2, @3], gBNext);
    __block int seen = 0, gone = 0;
    [gBTimer invalidate];
    gBTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
        if (gB != BWaitPost) { [t invalidate]; return; }
        UIWindow *win = KeyWindow();
        NSMutableArray *all = [NSMutableArray array];
        if (win) Walk(win, all, 0);
        BOOL composer = FindLabel(all, @[ @"Đăng" ], YES) != nil;
        if (composer) { seen++; gone = 0; return; }
        if (seen && ++gone >= 2) {                                   // màn soạn đã đóng sau khi bạn bấm Đăng
            [t invalidate]; gBTimer = nil;
            gB = BResting; gBPosted++;
            [[NSNotificationCenter defaultCenter] postNotificationName:@"MVFBBatchPosted" object:nil];
        }
    }];
}

static void BatchRest(void) {
    NSInteger lo = MAX([Pref(@"fbmBatchWaitMin", @30) integerValue], 5), hi = MAX([Pref(@"fbmBatchWaitMax", @90) integerValue], lo);
    __block NSInteger left = lo + arc4random_uniform((uint32_t)(hi - lo + 1));
    NSString *done = [NSString stringWithFormat:@"✓ đã đăng %ld", (long)gBPosted];
    BatchBar([NSString stringWithFormat:@"%@ · nghỉ %ld giây", done, (long)left], @[@0, @2, @3], gBTitle);
    [gBTimer invalidate];
    gBTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
        if (gB != BResting) { [t invalidate]; return; }
        if (--left <= 0) { [t invalidate]; gBTimer = nil; BatchBegin(); return; }
        BatchBar([NSString stringWithFormat:@"%@ · nghỉ %ld giây", done, (long)left], @[@0, @2, @3], gBTitle);
    }];
}

// Trạng thái từ CopyHTPN (MVFBBatch.m)
static void BatchState(NSNotification *n) {
    NSDictionary *s = n.userInfo;
    gBTotal = [s[@"total"] integerValue];
    gBIdx = [s[@"index"] integerValue];
    gBTitle = s[@"title"]; gBNext = s[@"next"];
    if ([s[@"done"] boolValue]) {
        [gBTimer invalidate]; gBTimer = nil;
        gB = BIdle; gBGen++;
        BatchBar([NSString stringWithFormat:@"xong lượt: đã đăng %ld/%ld căn", (long)[s[@"posted"] integerValue], (long)gBTotal], @[], nil);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (gB == BIdle) BatchHide(); });
        return;
    }
    if (![s[@"active"] boolValue]) return;
    if (gB == BIdle) { gBPosted = 0; BatchBegin(); return; }            // căn đầu: ô viết bài thường đang mở sẵn
    if (gB == BResting) BatchRest();                                    // sau khi đăng / bỏ qua: nghỉ rồi căn tiếp
}

// ---- Nhắc giờ đăng: thông báo theo giờ đặt + hỏi khi mở Facebook trong 30 phút sau giờ đó ----
static NSArray<NSNumber *> *BatchTimes(void) {                          // phút trong ngày
    NSMutableArray *out = [NSMutableArray array];
    NSString *raw = [Pref(@"fbmBatchTimes", @"") description];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"(\\d{1,2})\\s*[:hH.]\\s*(\\d{0,2})" options:0 error:nil];
    for (NSTextCheckingResult *m in [re matchesInString:raw options:0 range:NSMakeRange(0, raw.length)]) {
        NSInteger h = [[raw substringWithRange:[m rangeAtIndex:1]] integerValue];
        NSRange mr = [m rangeAtIndex:2];
        NSInteger mi = mr.length ? [[raw substringWithRange:mr] integerValue] : 0;
        if (h < 24 && mi < 60) [out addObject:@(h * 60 + mi)];
    }
    return out;
}

static void BatchSchedule(void) {
    UNUserNotificationCenter *c = UNUserNotificationCenter.currentNotificationCenter;
    NSArray *times = BatchTimes();
    [c getPendingNotificationRequestsWithCompletionHandler:^(NSArray<UNNotificationRequest *> *reqs) {
        NSMutableArray *old = [NSMutableArray array];
        for (UNNotificationRequest *r in reqs) if ([r.identifier hasPrefix:@"fbmagic.batch."]) [old addObject:r.identifier];
        [c removePendingNotificationRequestsWithIdentifiers:old];
        for (NSNumber *t in times) {
            NSDateComponents *dc = [NSDateComponents new];
            dc.hour = t.integerValue / 60; dc.minute = t.integerValue % 60;
            UNMutableNotificationContent *ct = [UNMutableNotificationContent new];
            ct.title = @"FBMagic · Đến giờ đăng";
            ct.body = @"Mở Facebook để bắt đầu lượt đăng nhiều bài (bạn vẫn tự bấm Đăng).";
            ct.sound = UNNotificationSound.defaultSound;
            UNNotificationRequest *r = [UNNotificationRequest requestWithIdentifier:[NSString stringWithFormat:@"fbmagic.batch.%@", t]
                content:ct trigger:[UNCalendarNotificationTrigger triggerWithDateMatchingComponents:dc repeats:YES]];
            [c addNotificationRequest:r withCompletionHandler:nil];
        }
    }];
}

static UIViewController *BatchTopVC(void) {
    UIViewController *vc = KeyWindow().rootViewController;
    while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) vc = vc.presentedViewController;
    return vc;
}

static void BatchMaybePrompt(void) {
    if (gB != BIdle) return;
    NSDateComponents *now = [NSCalendar.currentCalendar components:NSCalendarUnitHour | NSCalendarUnitMinute fromDate:[NSDate date]];
    NSInteger cur = now.hour * 60 + now.minute;
    for (NSNumber *t in BatchTimes()) {
        if (cur < t.integerValue || cur > t.integerValue + 30) continue;
        NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"yyyy-MM-dd";
        NSString *key = [NSString stringWithFormat:@"%@ %@", [f stringFromDate:[NSDate date]], t];
        if ([[NSUserDefaults.standardUserDefaults stringForKey:@"FBMBatchPrompted"] isEqualToString:key]) return;
        [NSUserDefaults.standardUserDefaults setObject:key forKey:@"FBMBatchPrompted"];
        UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"FBMagic · Đến giờ đăng %ld:%02ld", (long)(t.integerValue / 60), (long)(t.integerValue % 60)]
            message:@"Bắt đầu lượt đăng nhiều bài? Mở nhóm cần đăng trước, FBMagic dán sẵn, bạn bấm Đăng." preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Để sau" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Chọn căn" style:UIAlertActionStyleDefault handler:^(id _) {
            [[NSNotificationCenter defaultCenter] postNotificationName:@"MVFBBatchRequest" object:nil];
        }]];
        [BatchTopVC() presentViewController:a animated:YES completion:nil];
        return;
    }
}

static void SetupBatch(void) {
    // tiết kiệm pin: hết việc 60 giây (không gõ, không lượt đăng, không đang tích) thì tắt giả VoiceOver
    if (VOSaveMode()) gVOOn = NO;
    [NSTimer scheduledTimerWithTimeInterval:15 repeats:YES block:^(NSTimer *t) {
        if (!VOSaveMode()) { gVOOn = YES; return; }
        if (gB != BIdle || gRunning) { gVOUntil = CFAbsoluteTimeGetCurrent() + 60; return; }
        if (gVOOn && CFAbsoluteTimeGetCurrent() > gVOUntil) {
            gVOOn = NO;
            [[NSNotificationCenter defaultCenter] postNotificationName:UIAccessibilityVoiceOverStatusDidChangeNotification object:nil];
        }
    }];
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserverForName:@"FBMBatchState" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { BatchState(n); }];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        BatchSchedule();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ BatchMaybePrompt(); });
    }];
}

// Công tắc trong CopyHTPN (Cài đặt → mục FBMagic → Bật trong ứng dụng): tắt app nào thì FBMagic không chạy ở đó
static BOOL AppEnabled(NSString *bid) {
    int bit = [bid isEqualToString:@"com.facebook.Facebook"] ? 1 : [bid isEqualToString:@"com.facebook.Messenger"] ? 2 : [bid hasPrefix:@"vn.com.vng.zingalo"] ? 4 : 0;
    if (!bit) return YES;
    int tok = 0; uint64_t v = 0;
    if (notify_register_check("com.htpn.fbmagic/apps", &tok) == NOTIFY_STATUS_OK) { notify_get_state(tok, &v); notify_cancel(tok); }
    if (v & (1ULL << 8)) return !(v & (uint64_t)bit);
    // CopyHTPN chưa gửi trạng thái (SpringBoard vừa khởi động): đọc bản cài đặt đã chép vào app
    NSString *key = bit == 1 ? @"fbmAppFacebook" : bit == 2 ? @"fbmAppMessenger" : @"fbmAppZalo";
    return [Pref(key, @YES) boolValue];
}

%ctor {
    // Facebook: tích nhóm + nút đũa đăng tin. Messenger: chỉ nút đũa để gửi căn cho khách.
    if ([NSBundle.mainBundle.bundleIdentifier hasPrefix:@"vn.com.vng.zingalo"]) return;   // đã bỏ Zalo
    if (!AppEnabled(NSBundle.mainBundle.bundleIdentifier)) return;   // đã tắt cho app này
    BOOL fb = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.facebook.Facebook"];
    if (fb) {
        %init(FBOnly);
        %init(FBOnly2);
        EnableAutomationAX();
    }
    dispatch_async(dispatch_get_main_queue(), ^{ SetupFab(); if (fb) SetupBatch(); });
}
