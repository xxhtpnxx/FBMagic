// FBMagic - tự tích sẵn các nhóm trong màn "Thêm nhóm" của app Facebook
// Bạn vẫn tự mở màn chia sẻ; tweak chỉ bấm hộ các ô và nút Lưu (tối đa 10 nhóm như FB cho phép).

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>

// ===== CẤU HÌNH =====
static NSArray<NSString *> *GroupList(void) {
    return @[
        @"CHO THUÊ NHÀ CHUNG CƯ HÀ ĐÔNG GIÁ RẺ",
        @"CHO THUÊ NHÀ HÀ ĐÔNG - HÀ NỘI",
    ];
}
// Cài đặt: chỉnh trong Cài đặt iOS → CopyHTPN → mục FBMagic.
// SpringBoard chép sang <app>/tmp/CopyHTPN/settings.plist mỗi khi làm mới dữ liệu cho Facebook.
static NSDictionary *Settings(void) {
    static NSDictionary *cache; static CFAbsoluteTime at = 0;
    if (!cache || CFAbsoluteTimeGetCurrent() - at > 5) {
        cache = [NSDictionary dictionaryWithContentsOfFile:[NSHomeDirectory() stringByAppendingPathComponent:@"tmp/CopyHTPN/settings.plist"]] ?: @{};
        at = CFAbsoluteTimeGetCurrent();
    }
    return cache;
}
static id Pref(NSString *k, id def) { id v = Settings()[k]; return v ?: def; }
#define kPickFirstN   ((int)MIN(MAX([Pref(@"fbmGroupCount", @8) intValue], 1), 10))  // tích N nhóm trên cùng
#define kAutoSave     ([Pref(@"fbmAutoSave", @YES) boolValue])                       // tự bấm Lưu
#define kShowDebug    ([Pref(@"fbmShowStatus", @NO) boolValue])                      // thanh trạng thái
#define kFabEnabled   ([Pref(@"fbmEnabled", @YES) boolValue])                        // nút đũa
#define kPasteDelay   ([Pref(@"fbmPasteDelay", @3.5) doubleValue])                   // chờ sau lần dán cuối
static NSString *const kScreenTitle = @"Thêm nhóm";
static NSString *const kSaveTitle   = @"Lưu";
static NSString *const kRowMarker   = @"Lần truy cập gần nhất";
// ====================

// --- Ép Facebook dựng cây accessibility (nhãn chữ cho từng ô). FB chỉ dựng khi nghĩ VoiceOver đang bật.
%group FBOnly
%hookf(BOOL, UIAccessibilityIsVoiceOverRunning) { return YES; }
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

static int Limit(void) { return kPickFirstN > 0 ? MIN(kPickFirstN, 10) : 10; }

// Trả về các dòng nhóm đang hiện: [{name, el, f}] xếp từ trên xuống
static NSArray<NSDictionary *> *ScanRows(UIWindow *win) {
    NSMutableArray *all = [NSMutableArray array];
    Walk(win, all, 0);
    NSMutableArray *rows = [NSMutableArray array];
    for (id el in all) {
        NSString *raw = Label(el);
        NSRange m = [raw rangeOfString:kRowMarker options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch];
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

static void Step(void) {
    UIWindow *win = KeyWindow();
    NSArray *rows = win ? ScanRows(win) : @[];

    for (NSDictionary *r in rows) if (![gSeen containsObject:r[@"name"]]) [gSeen addObject:r[@"name"]];

    if ((int)gTapped.count < Limit()) {
        for (NSDictionary *r in rows) {
            NSString *name = r[@"name"];
            if ([gTapped containsObject:name] || !Wanted(name)) continue;
            [gTapped addObject:name];
            if (!IsChecked(r[@"el"])) Tap(r[@"el"], win, YES);
            Debug([NSString stringWithFormat:@"đang tích %lu/%d", (unsigned long)gTapped.count, Limit()]);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ Step(); });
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
        gRunning = NO; return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIWindow *w = KeyWindow();
        NSMutableArray *all = [NSMutableArray array];
        Walk(w, all, 0);
        NSString *save = Norm(kSaveTitle);
        BOOL ok = NO, found = NO;
        for (id el in all) if ([Norm(Label(el)) isEqualToString:save]) { found = YES; ok = Tap(el, w, NO); break; }
        Debug(found ? [NSString stringWithFormat:@"đã tích %d nhóm, Lưu: %@", picked, ok ? @"OK" : @"lỗi"]
                    : [NSString stringWithFormat:@"đã tích %d nhóm, không thấy nút Lưu", picked]);
        gRunning = NO;
    });
}

static void Tick(void) {
    if (gRunning) return;
    UIWindow *win = KeyWindow();
    if (!win) return;
    NSMutableArray *all = [NSMutableArray array];
    Walk(win, all, 0);
    NSString *title = Norm(kScreenTitle);
    BOOL onScreen = NO;
    for (id el in all) if ([Norm(Label(el)) isEqualToString:title]) { onScreen = YES; break; }
    if (!onScreen) { gDone = NO; return; }
    if (gDone) return;
    if (!ScanRows(win).count) return;          // danh sách chưa dựng xong
    gDone = YES; gRunning = YES;
    gSeen = [NSMutableArray array];
    gTapped = [NSMutableSet set];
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
static NSString *const kSearchHint = @"Tìm kiếm nhóm";

static BOOL IsGroupSearch(UITextField *tf) {
    NSString *ph = tf.placeholder ?: tf.attributedPlaceholder.string;
    return ph.length && [Norm(ph) containsString:Norm(kSearchHint)];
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
+ (void)tap {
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
        [b addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:[FBMagicFab class] action:@selector(pan:)]];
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
    if (btn && Tap(btn, win, NO)) { Toast(@"đã dán, đang mở Thêm nhóm"); return; }   // UITextField hook lo phần tích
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

%ctor {
    // Facebook: tích nhóm + nút đũa đăng tin. Messenger / Zalo: chỉ nút đũa để gửi căn cho khách.
    BOOL fb = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.facebook.Facebook"];
    if (fb) {
        %init(FBOnly);
        %init(FBOnly2);
        EnableAutomationAX();
    }
    dispatch_async(dispatch_get_main_queue(), ^{ SetupFab(); });
}
