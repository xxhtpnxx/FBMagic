// FBAutoTick - tự tích sẵn các nhóm trong màn "Thêm nhóm" của app Facebook
// Bạn vẫn tự mở màn chia sẻ; tweak chỉ bấm hộ các ô và nút Lưu (tối đa 10 nhóm như FB cho phép).

#import <UIKit/UIKit.h>

// ===== CẤU HÌNH =====
// Tên nhóm: chỉ cần một đoạn chữ có trong tên, không phân biệt hoa/thường và dấu.
static NSArray<NSString *> *GroupList(void) {
    return @[
        @"CHO THUÊ NHÀ CHUNG CƯ HÀ ĐÔNG GIÁ RẺ",
        @"CHO THUÊ NHÀ HÀ ĐÔNG - HÀ NỘI",
        @"CHO THUÊ NHÀ NGUYÊN CĂN HÀ ĐÔNG - HÀ NỘI",
        @"Cho Thuê Chung cư - Nhà nguyên căn Hà Đông",
        @"Thuê và Cho Thuê Nhà Hà Đông",
    ];
}
static const int  kPickFirstN = 8;        // >0: tích N nhóm đầu danh sách (bỏ qua GroupList). 0: tích theo tên
static const BOOL kAutoSave = YES;        // NO = chỉ tích, bạn tự bấm Lưu
static NSString *const kScreenTitle = @"Thêm nhóm";
static NSString *const kSaveTitle   = @"Lưu";
// ====================

static BOOL gDoneForThisScreen = NO;

static NSString *Norm(NSString *s) {
    if (!s) return @"";
    NSString *t = [s stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch
                                         locale:[NSLocale localeWithLocaleIdentifier:@"vi_VN"]];
    return [t stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
}

// Duyệt cả cây view lẫn accessibilityElements (FB vẽ bằng ComponentKit nên ô không phải UITableViewCell chuẩn)
static void Walk(id node, NSMutableArray *out, int depth) {
    if (!node || depth > 60) return;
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
    return l ?: @"";
}

static BOOL IsChecked(id el) {
    UIAccessibilityTraits t = 0;
    @try { t = [el accessibilityTraits]; } @catch (__unused id e) {}
    NSString *val = nil;
    @try { val = [el accessibilityValue]; } @catch (__unused id e) {}
    return (t & UIAccessibilityTraitSelected) || [Norm(val) isEqualToString:@"1"] ||
           [Norm(val) containsString:Norm(@"đã chọn")];
}

static BOOL Tap(id el) {
    BOOL ok = NO;
    @try { ok = [el accessibilityActivate]; } @catch (__unused id e) {}
    if (!ok && [el isKindOfClass:[UIControl class]]) {
        [(UIControl *)el sendActionsForControlEvents:UIControlEventTouchUpInside];
        ok = YES;
    }
    return ok;
}

static UIWindow *KeyWindow(void) {
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) if (w.isKeyWindow) return w;
    }
    return nil;
}

static void Tick(void) {
    UIWindow *win = KeyWindow();
    if (!win) return;

    NSMutableArray *all = [NSMutableArray array];
    Walk(win, all, 0);

    BOOL onScreen = NO;
    for (id el in all) if ([Label(el) isEqualToString:kScreenTitle]) { onScreen = YES; break; }
    if (!onScreen) { gDoneForThisScreen = NO; return; }   // rời màn hình -> lần sau chạy lại
    if (gDoneForThisScreen) return;
    gDoneForThisScreen = YES;

    int picked = 0;
    if (kPickFirstN > 0) {
        // Mỗi dòng nhóm có dòng phụ "Lần truy cập gần nhất của bạn..." -> dùng để nhận ra dòng nhóm
        NSString *marker = Norm(@"Lần truy cập gần nhất");
        NSMutableArray *rows = [NSMutableArray array];
        for (id el in all) {
            if (![Norm(Label(el)) containsString:marker]) continue;
            CGRect f = CGRectZero;
            @try { f = [el accessibilityFrame]; } @catch (__unused id e) {}
            if (CGRectIsEmpty(f)) continue;
            // Gộp các phần tử lồng nhau trên cùng một dòng, giữ phần tử ngoài cùng (dòng đầy đủ)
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
        for (NSDictionary *r in rows) {
            if (picked >= kPickFirstN) break;
            id el = r[@"el"];
            if (IsChecked(el) || Tap(el)) picked++;
        }
        NSLog(@"[FBAutoTick] thấy %lu dòng nhóm", (unsigned long)rows.count);
    } else {
        NSArray *wanted = GroupList();
        for (id el in all) {
            if (picked >= 10) break;
            NSString *n = Norm(Label(el));
            if (!n.length) continue;
            for (NSString *g in wanted) {
                if ([n containsString:Norm(g)]) {
                    if (!IsChecked(el) && Tap(el)) picked++;
                    break;
                }
            }
        }
    }
    NSLog(@"[FBAutoTick] đã tích %d nhóm", picked);

    if (kAutoSave && picked > 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            NSMutableArray *again = [NSMutableArray array];
            Walk(KeyWindow(), again, 0);
            for (id el in again) if ([Label(el) isEqualToString:kSaveTitle]) { Tap(el); break; }
        });
    }
}

%ctor {
    // Bật cây accessibility để FB dựng nhãn cho các ô
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [NSTimer scheduledTimerWithTimeInterval:0.7 repeats:YES block:^(__unused NSTimer *t) { Tick(); }];
    });
}
