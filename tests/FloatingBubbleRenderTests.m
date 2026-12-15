#import "LarpNotch.h"
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <assert.h>

// No windows or screen capture. Render the same two opaque shapes twice on
// transparent groups. Only the HUD fixture is eligible for the app's styling.
enum { W = 3420, H = 160 };
static id filter(NSString *type) {
    Class cls = NSClassFromString(@"CAFilter");
    SEL sel = NSSelectorFromString(@"filterWithType:");
    assert([cls respondsToSelector:sel]);
    id (*create)(id, SEL, id) = (void *)[cls methodForSelector:sel];
    id f = create(cls, sel, type);
    assert(f);
    return f;
}

static CALayer *addPill(CALayer *group, Class cls, CGRect frame) {
    CALayer *pill = [cls layer];
    pill.name = @"SimpleViewDisplayItem-BubbleTest";
    pill.anchorPoint = CGPointZero;
    pill.frame = frame;
    pill.cornerCurve = @"id1";
    pill.cornerRadius = 18.75;
    pill.backgroundColor = NSColor.blackColor.CGColor;
    [group addSublayer:pill];
    return pill;
}

static CALayer *makeGroup(CALayer *root) {
    CALayer *group = [CALayer layer];
    group.anchorPoint = CGPointZero;
    group.bounds = root.bounds;
    group.contentsScale = 2;
    [root addSublayer:group];
    return group;
}

static int bridgedRows(CARenderer *renderer, id<MTLCommandQueue> queue, id<MTLTexture> tex,
                       int bubbleCenter, int *minimumGap) {
    [CATransaction flush];
    [renderer beginFrameAtTime:CACurrentMediaTime() timeStamp:NULL];
    [renderer addUpdateRect:renderer.bounds];
    [renderer render];
    [renderer endFrame];
    id<MTLCommandBuffer> fence = [queue commandBuffer];
    [fence commit];
    [fence waitUntilCompleted];
    assert(fence.status == MTLCommandBufferStatusCompleted);
    static uint8_t pixels[H][W][4];
    [tex getBytes:pixels bytesPerRow:W * 4 fromRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0];
    int bridged = 0;
    *minimumGap = W;
    for (int y = 0; y < 38; y++) {
        uint8_t (*row)[4] = pixels[H-1-y];
        int run = 0, best = 0;
        for (int x = 1972; x < bubbleCenter; x++) {
            run = row[x][0] > 200 ? run + 1 : 0;
            if (run > best) best = run;
        }
        if (best < 2) bridged++;
        if (best < *minimumGap) *minimumGap = best;
        // A vanished or clipped bubble is not a passing result.
        if (y >= 14) assert(row[1950][0] < 40 && row[bubbleCenter][0] < 40);
    }
    return bridged;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        id<MTLDevice> gpu = MTLCreateSystemDefaultDevice();
        if (!gpu) { fprintf(stderr, "Metal required for offscreen bubble test\n"); return 2; }
        id<MTLCommandQueue> queue = [gpu newCommandQueue];
        MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:
            MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO];
        desc.storageMode = MTLStorageModeShared;
        desc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        id<MTLTexture> tex = [gpu newTextureWithDescriptor:desc];
        CARenderer *renderer = [CARenderer rendererWithMTLTexture:tex
            options:@{kCARendererMetalCommandQueue:queue}];
        renderer.bounds = CGRectMake(0,0,W,H);
        NIConfig cfg = NI_DEFAULT_CONFIG;
        cfg.squareTopCorners = cfg.matchCornerRadius = cfg.floatingBubbles = YES;
        assert(NIInstallCornerHooks(cfg, OS_LOG_DISABLED));
        Class gated = objc_allocateClassPair(CALayer.class, "MBGated_BubbleRenderTest", 0);
        objc_registerClassPair(gated);
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        CALayer *root = [CALayer layer];
        root.geometryFlipped = YES;
        root.anchorPoint = CGPointZero;
        root.bounds = CGRectMake(0,0,W/2,H/2);
        root.transform = CATransform3DMakeScale(2,2,1);
        root.backgroundColor = NSColor.whiteColor.CGColor;
        CALayer *group = makeGroup(root);
        id blur = filter(@"gaussianBlur"), threshold = filter(@"alphaThreshold");
        [blur setValue:@6 forKey:@"inputRadius"];
        [threshold setValue:@0.5 forKey:@"inputAmount"];
        NSArray *filters = @[blur, threshold];
        group.filters = filters;
        CALayer *main = addPill(group, gated, CGRectMake(724,0.5,262,37.5));
        CAShapeLayer *ear = (CAShapeLayer *)main.sublayers.firstObject;
        assert(ear.path && [group.filters isEqualToArray:filters]);
        CGPathRef fullEar = CGPathCreateCopy(ear.path);
        CALayer *bubble = addPill(group, gated, CGRectMake(994,0.5,38,37.5));
        // Exercise the transition where the full ear is still being presented.
        ear.path = fullEar;
        CALayer *control = makeGroup(root);
        control.filters = filters;
        CALayer *reference = addPill(control, CALayer.class, main.frame);
        reference.maskedCorners = main.maskedCorners;
        CAShapeLayer *referenceEar = [CAShapeLayer layer];
        referenceEar.anchorPoint = CGPointZero;
        referenceEar.bounds = ear.bounds;
        referenceEar.path = fullEar;
        [reference addSublayer:referenceEar];
        CGPathRelease(fullEar);
        addPill(control, CALayer.class, bubble.frame);
        assert(!group.backgroundColor && !control.backgroundColor);
        group.hidden = YES;
        renderer.layer = root;
        [CATransaction commit];
        int gap = 0;
        int before = bridgedRows(renderer,queue,tex,2026,&gap);
        printf("Control: %d/38 rows bridged\n", before);
        assert(before > 0);
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        control.hidden = YES;
        group.hidden = NO;
        [CATransaction commit];
        int after = bridgedRows(renderer,queue,tex,2026,&gap);
        printf("Floating: %d/38 rows bridged, narrowest gap %d px\n",after,gap);
        if (after || gap < 6) return 1;
        // Simulate the separated part of a spring. Vary the gap between
        // 6 and 10 pt, replace the filter chain, and allow the ear to settle.
        int minimum = gap;
        id nextBlur = filter(@"gaussianBlur");
        [nextBlur setValue:@9 forKey:@"inputRadius"];
        NSArray *replacement = @[nextBlur,threshold];
        for (int frame = 0; frame < 42; frame++) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            if (frame == 16) group.filters = replacement;
            CGFloat x = 994.0 + 2.0 * sin(frame * 0.4);
            bubble.position = CGPointMake(x,0.5);
            if (frame < 21) ear.path = referenceEar.path;
            [CATransaction commit];
            int joined = bridgedRows(renderer,queue,tex,(int)lround((x+19)*2),&gap);
            if (joined || gap < 6) {
                fprintf(stderr,"frame %d: %d rows joined, gap %d px\n",frame,joined,gap);
                return 1;
            }
            minimum = MIN(minimum,gap);
        }
        printf("Motion: 42/42 frames clear, narrowest gap %d px\n",minimum);
        assert([[blur valueForKey:@"enabled"] boolValue]);
        assert([control.filters.firstObject isEqual:blur]);
        cfg.floatingBubbles = NO;
        NIUpdateCornerConfig(cfg, OS_LOG_DISABLED);
        assert([group.filters isEqualToArray:replacement]);
        cfg.floatingBubbles = YES;
        NIUpdateCornerConfig(cfg, OS_LOG_DISABLED);
        assert(![[group.filters.firstObject valueForKey:@"enabled"] boolValue]);
        assert(group.filters.lastObject == threshold && group.filters.count == 2);
        id otherBlur = filter(@"gaussianBlur");
        group.filters = @[otherBlur, nextBlur, threshold, otherBlur];
        assert(group.filters.firstObject == otherBlur && group.filters.lastObject == otherBlur);
        assert(![[group.filters[1] valueForKey:@"enabled"] boolValue]);
        group.filters = @[group.filters[1]];
        assert(group.filters.firstObject == nextBlur);
        group.filters = replacement;
        assert(![[group.filters.firstObject valueForKey:@"enabled"] boolValue]);
        [bubble removeFromSuperlayer];
        main.position = CGPointMake(724, 0.5);
        assert([group.filters isEqualToArray:replacement]);
        group.sublayers = @[main,bubble];
        assert(![[group.filters.firstObject valueForKey:@"enabled"] boolValue]);
        cfg.enabled = NO;
        NIUpdateCornerConfig(cfg, OS_LOG_DISABLED);
        assert([group.filters isEqualToArray:replacement]);
        puts("Filter replacement, single pill, unrelated layers and toggle restoration passed");
        return 0;
    }
}
