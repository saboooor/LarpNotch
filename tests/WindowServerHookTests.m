#define NI_NO_APPKIT 1
#import "LarpNotch.h"
#import <CoreGraphics/CoreGraphics.h>
#import <math.h>
#import <stdio.h>
#import <string.h>

// Synthetic 9-point CoreUI physical mm top-left corner wedge matching MacBook Air (W=290.306, H=188.819, r=4.019mm).
// CoreUI Y-down coordinates: (0,0) = top-left apex, (0,H) = bottom-left apex.
static CGPathRef createSyntheticCoreUITopCornerPath(BOOL isRight, double W, double cornerSpanMM) {
    CGMutablePathRef p = CGPathCreateMutable();
    const double ax = isRight ? W : 0.0;
    const double dir = isRight ? -1.0 : 1.0;

    // 1 MoveTo + 1 LineTo + 7 CurveTo + CloseSubpath -> 9 anchor points (required by SkyLight's get_simplified_corner_path).
    CGPathMoveToPoint(p, NULL, ax, 0.0);
    CGPathAddLineToPoint(p, NULL, ax + dir * cornerSpanMM, 0.0);
    for (int i = 1; i <= 7; i++) {
        double t = (double)i / 7.0;
        double ang = (M_PI * 0.5) * t;
        double x = ax + dir * cornerSpanMM * (1.0 - sin(ang));
        double y = cornerSpanMM * (1.0 - cos(ang));
        CGPathAddCurveToPoint(p, NULL, x, y, x, y, x, y);
    }
    CGPathCloseSubpath(p);
    return p;
}

static int countPathPoints(CGPathRef path) {
    __block int count = 0;
    CGPathApplyWithBlock(path, ^(const CGPathElement *el) {
        if (el->type != kCGPathElementCloseSubpath) count++;
    });
    return count;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        const double W = 290.306;
        const double H = 188.819;
        const double spanMM = 6.135;
        const double topRadMM = 4.019;
        const CGRect outline = CGRectMake(0.0, 0.0, W, H);

        // 1. Auto 1:1 vertical mirror for BL (shape 5 -> 7) and BR (shape 6 -> 8).
        CGPathRef tl = createSyntheticCoreUITopCornerPath(NO, W, spanMM);
        CGPathRef tr = createSyntheticCoreUITopCornerPath(YES, W, spanMM);

        double blRad = 0.0, brRad = 0.0;
        CGPathRef bl = NICreateMirroredBottomCornerPhysicalPath(tl, outline, NO, topRadMM, 1.0, &blRad);
        CGPathRef br = NICreateMirroredBottomCornerPhysicalPath(tr, outline, YES, topRadMM, 1.0, &brRad);
        if (!bl || !br) {
            fprintf(stderr, "FAIL: mirrored physical bottom corner path creation failed\n");
            return 1;
        }
        if (countPathPoints(bl) != 9 || countPathPoints(br) != 9) {
            fprintf(stderr, "FAIL: point count must remain 9 for SkyLight get_simplified_corner_path (bl=%d br=%d)\n",
                    countPathPoints(bl), countPathPoints(br));
            return 1;
        }
        if (fabs(blRad - topRadMM) > 1e-6 || fabs(brRad - topRadMM) > 1e-6) {
            fprintf(stderr, "FAIL: mirrored radius mismatch (bl=%.4f br=%.4f expected=%.4f)\n", blRad, brRad, topRadMM);
            return 1;
        }

        CGRect blBox = CGPathGetPathBoundingBox(bl);
        CGRect brBox = CGPathGetPathBoundingBox(br);
        if (fabs(CGRectGetMinX(blBox) - 0.0) > 1e-3 ||
            fabs(CGRectGetMaxY(blBox) - H) > 1e-3 ||
            fabs(blBox.size.width - spanMM) > 1e-2 ||
            fabs(blBox.size.height - spanMM) > 1e-2) {
            fprintf(stderr, "FAIL: BL bounding box invalid: (%.3f, %.3f, %.3f, %.3f)\n",
                    blBox.origin.x, blBox.origin.y, blBox.size.width, blBox.size.height);
            return 1;
        }
        if (fabs(CGRectGetMaxX(brBox) - W) > 1e-3 ||
            fabs(CGRectGetMaxY(brBox) - H) > 1e-3 ||
            fabs(brBox.size.width - spanMM) > 1e-2 ||
            fabs(brBox.size.height - spanMM) > 1e-2) {
            fprintf(stderr, "FAIL: BR bounding box invalid: (%.3f, %.3f, %.3f, %.3f)\n",
                    brBox.origin.x, brBox.origin.y, brBox.size.width, brBox.size.height);
            return 1;
        }

        // 2. Scaled custom radius (scale = 0.5 -> half span & half radius, still anchored at bottom-left / bottom-right apex).
        double scaledBLRad = 0.0, scaledBRRad = 0.0;
        CGPathRef scaledBL = NICreateMirroredBottomCornerPhysicalPath(tl, outline, NO, topRadMM, 0.5, &scaledBLRad);
        CGPathRef scaledBR = NICreateMirroredBottomCornerPhysicalPath(tr, outline, YES, topRadMM, 0.5, &scaledBRRad);
        CGRect sblBox = CGPathGetPathBoundingBox(scaledBL);
        CGRect sbrBox = CGPathGetPathBoundingBox(scaledBR);
        if (!scaledBL || !scaledBR ||
            countPathPoints(scaledBL) != 9 || countPathPoints(scaledBR) != 9 ||
            fabs(scaledBLRad - topRadMM * 0.5) > 1e-6 ||
            fabs(scaledBRRad - topRadMM * 0.5) > 1e-6 ||
            fabs(CGRectGetMinX(sblBox) - 0.0) > 1e-3 ||
            fabs(CGRectGetMaxY(sblBox) - H) > 1e-3 ||
            fabs(sblBox.size.width - spanMM * 0.5) > 1e-2 ||
            fabs(CGRectGetMaxX(sbrBox) - W) > 1e-3 ||
            fabs(CGRectGetMaxY(sbrBox) - H) > 1e-3 ||
            fabs(sbrBox.size.width - spanMM * 0.5) > 1e-2) {
            fprintf(stderr, "FAIL: scaled physical bottom corner geometry invalid\n");
            return 1;
        }

        // 2b. Bottom-corner soft-cursor ROI calculation in global CG top-left coordinates.
        CGRect roi = NIComputeBottomCornerSoftCursorROI(CGRectMake(0.0, 0.0, 1710.0, 1112.0), 23.67);
        if (CGRectIsNull(roi) ||
            fabs(roi.origin.x - 0.0) > 1e-4 ||
            fabs(roi.size.width - 1710.0) > 1e-4 ||
            fabs(roi.size.height - 60.0) > 1e-4 ||
            fabs(CGRectGetMaxY(roi) - 1112.0) > 1e-4) {
            fprintf(stderr, "FAIL: unexpected soft-cursor ROI (%.2f, %.2f, %.2f, %.2f)\n",
                    roi.origin.x, roi.origin.y, roi.size.width, roi.size.height);
            return 1;
        }
        CGRect offsetROI = NIComputeBottomCornerSoftCursorROI(CGRectMake(-1710.0, 200.0, 1710.0, 1112.0), 10.0);
        if (CGRectIsNull(offsetROI) ||
            fabs(offsetROI.origin.x - (-1710.0)) > 1e-4 ||
            fabs(offsetROI.size.height - 32.0) > 1e-4 ||
            fabs(CGRectGetMaxY(offsetROI) - 1312.0) > 1e-4) {
            fprintf(stderr, "FAIL: offset display soft-cursor ROI invalid\n");
            return 1;
        }
        if (!CGRectIsNull(NIComputeBottomCornerSoftCursorROI(CGRectZero, 24.0))) {
            fprintf(stderr, "FAIL: empty display bounds must produce CGRectNull ROI\n");
            return 1;
        }

        // 2c. Per-corner window-local soft-cursor ROI rect (extended 48 pt upward for cursor tail).
        CGRect localCorner = NIComputeCornerWindowSoftCursorLocalRect(23.67);
        if (fabs(localCorner.origin.x - 0.0) > 1e-4 ||
            fabs(localCorner.origin.y - 0.0) > 1e-4 ||
            fabs(localCorner.size.width - 48.0) > 1e-4 ||
            fabs(localCorner.size.height - 96.0) > 1e-4) {
            fprintf(stderr, "FAIL: unexpected corner local soft-cursor rect (%.2f, %.2f, %.2f, %.2f)\n",
                    localCorner.origin.x, localCorner.origin.y, localCorner.size.width, localCorner.size.height);
            return 1;
        }
        CGRect fallbackLocalCorner = NIComputeCornerWindowSoftCursorLocalRect(0.0);
        if (fabs(fallbackLocalCorner.size.width - 48.0) > 1e-4 ||
            fabs(fallbackLocalCorner.size.height - 96.0) > 1e-4) {
            fprintf(stderr, "FAIL: fallback corner local soft-cursor rect invalid\n");
            return 1;
        }

        CGPathRelease(scaledBL);
        CGPathRelease(scaledBR);
        CGPathRelease(bl);
        CGPathRelease(br);
        CGPathRelease(tl);
        CGPathRelease(tr);

        if (argc == 2 && strcmp(argv[1], "--portable") == 0) {
            puts("WindowServer geometry and cursor fixtures passed (host symbol check excluded)");
            return 0;
        }

        // 3. Read-only SkyLight LC_SYMTAB symbol resolution check (never hooks or touches WindowServer).
        BOOL hasHookSlot = NO, hasRefreshSymbols = NO;
        BOOL resolvedAll = NIResolveWindowServerSymbolsForTesting(&hasHookSlot, &hasRefreshSymbols);
        if (!resolvedAll || !hasHookSlot || !hasRefreshSymbols) {
            fprintf(stderr, "FAIL: SkyLight LC_SYMTAB symbols did not resolve (hookSlot=%d refresh=%d)\n",
                    hasHookSlot, hasRefreshSymbols);
            return 1;
        }

        printf("WindowServerHook fixture passed (points=9 hookSlot=%d refreshSymbols=%d)\n",
               hasHookSlot, hasRefreshSymbols);
        return 0;
    }
}
