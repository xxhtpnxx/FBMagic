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
static const int  kPickFirstN = 8;     // >0: tích N nhóm đầu danh sách. 0: tích theo GroupList
static const BOOL kAutoSave   = YES;   // NO = chỉ tích, bạn tự bấm Lưu
static const BOOL kShowDebug  = YES;   // hiện dòng trạng thái nhỏ trên màn hình để dò lỗi
static NSString *const kScreenTitle = @"Thêm nhóm";
static NSString *const kSaveTitle   = @"Lưu";
static NSString *const kRowMarker   = @"Lần truy cập gần nhất";
// ====================

// --- Ép Facebook dựng cây accessibility (nhãn chữ cho từng ô). FB chỉ dựng khi nghĩ VoiceOver đang bật.
%hookf(BOOL, UIAccessibilityIsVoiceOverRunning) { return YES; }

static void EnableAutomationAX(void) {
    void *h = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW);
    if (!h) return;
    void (*setAuto)(int) = (void (*)(int))dlsym(h, "_AXSSetAutomationEnabled");
    if (setAuto) setAuto(1);
    void (*setApp)(int) = (void (*)(int))dlsym(h, "_AXSApplicationAccessibilitySetEnabled");
    if (setApp) setApp(1);
}

// --- Dòng trạng thái để dò lỗi
static void Debug(NSString *msg) {
    NSLog(@"[FBMagic] %@", msg);
    if (!kShowDebug) return;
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

static BOOL gDone = NO;

static void Tick(void) {
    UIWindow *win = KeyWindow();
    if (!win) return;

    NSMutableArray *all = [NSMutableArray array];
    Walk(win, all, 0);

    NSString *title = Norm(kScreenTitle), *marker = Norm(kRowMarker);
    BOOL onScreen = NO;
    NSUInteger labeled = 0;
    for (id el in all) {
        NSString *n = Norm(Label(el));
        if (n.length) labeled++;
        if ([n isEqualToString:title]) onScreen = YES;
    }
    if (!onScreen) {
        if (gDone) Debug(@"đang chờ màn Thêm nhóm");
        gDone = NO;
        static NSUInteger last;
        if (labeled != last) { last = labeled; Debug([NSString stringWithFormat:@"chờ màn Thêm nhóm (%lu nhãn)", (unsigned long)labeled]); }
        return;
    }
    if (gDone) return;
    gDone = YES;

    // Gom các dòng nhóm, gộp phần tử lồng nhau cùng một dòng, giữ phần tử lớn nhất
    NSMutableArray *rows = [NSMutableArray array];
    for (id el in all) {
        NSString *n = Norm(Label(el));
        if (![n containsString:marker]) continue;
        if (kPickFirstN == 0) {
            BOOL want = NO;
            for (NSString *g in GroupList()) if ([n containsString:Norm(g)]) { want = YES; break; }
            if (!want) continue;
        }
        CGRect f = AXFrame(el);
        if (CGRectIsEmpty(f) || f.origin.y > win.bounds.size.height) continue;
        BOOL merged = NO;
        for (NSMutableDictionary *r in rows) {
            CGRect rf = [r[@"f"] CGRectValue];
            if (fabs(CGRectGetMidY(rf) - CGRectGetMidY(f)) < 20) {
                if (f.size.width * f.size.height > rf.size.width * rf.size.height) {
                    r[@"el"] = el; r[@"f"] = [NSValue valueWithCGRect:f];
                }
                merged = YES; break;
            }
        }
        if (!merged) [rows addObject:[@{@"el": el, @"f": [NSValue valueWithCGRect:f]} mutableCopy]];
    }
    [rows sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        CGFloat ya = [a[@"f"] CGRectValue].origin.y, yb = [b[@"f"] CGRectValue].origin.y;
        return ya < yb ? NSOrderedAscending : (ya > yb ? NSOrderedDescending : NSOrderedSame);
    }];

    int limit = kPickFirstN > 0 ? kPickFirstN : 10;
    __block int picked = 0;
    NSArray *todo = [rows subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)limit, rows.count))];
    Debug([NSString stringWithFormat:@"thấy %lu dòng, đang tích %lu", (unsigned long)rows.count, (unsigned long)todo.count]);
    if (!todo.count) { gDone = NO; return; }   // chưa dựng xong danh sách -> thử lại lần sau

    // Bấm lần lượt, cách nhau 0.25s cho FB kịp cập nhật
    [todo enumerateObjectsUsingBlock:^(NSDictionary *r, NSUInteger i, __unused BOOL *stop) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * i * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            id el = r[@"el"];
            if (IsChecked(el) || Tap(el, win, YES)) picked++;
            Debug([NSString stringWithFormat:@"đã tích %d/%lu", picked, (unsigned long)todo.count]);
        });
    }];

    if (kAutoSave) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((0.25 * todo.count + 0.8) * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (picked == 0) { Debug(@"không bấm được ô nào"); return; }
            NSMutableArray *again = [NSMutableArray array];
            UIWindow *w = KeyWindow();
            Walk(w, again, 0);
            NSString *save = Norm(kSaveTitle);
            for (id el in again) {
                if ([Norm(Label(el)) isEqualToString:save]) {
                    BOOL ok = Tap(el, w, NO);
                    Debug([NSString stringWithFormat:@"đã tích %d nhóm, Lưu: %@", picked, ok ? @"OK" : @"lỗi"]);
                    return;
                }
            }
            Debug([NSString stringWithFormat:@"đã tích %d nhóm, không thấy nút Lưu", picked]);
        });
    }
}

%ctor {
    EnableAutomationAX();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        Debug(@"đã nạp");
        [NSTimer scheduledTimerWithTimeInterval:0.7 repeats:YES block:^(__unused NSTimer *t) { Tick(); }];
    });
}
