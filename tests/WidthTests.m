#import "ActivityMetrics.h"
#import <assert.h>
#import <stdio.h>

@protocol NITestFactory
- (instancetype)initWithMinimum:(double)minimum maximum:(double)maximum;
- (instancetype)initWithWidth:(id)width height:(id)height cornerRadius:(double)radius
                    edgeInsets:(id)insets clipMargin:(double)clip scaleFactor:(double)scale;
@end
@protocol NITestAperture
- (id<NIActivityItem>)expandedMetricsRequest;
- (id<NIActivityItem>)compactLeadingMetricsRequest;
- (id<NIActivityItem>)compactTrailingMetricsRequest;
- (id<NIActivityItem>)minimalMetricsRequest;
- (CGSize)obstructionSize;
- (double)obstructionTopMargin;
@end

static id makeItem(id dimension, double scale) {
    Class cls = NSClassFromString(@"ActivityUIServices.ActivityItemMetricsRequest");
    return [(id<NITestFactory>)[cls alloc] initWithWidth:dimension height:dimension cornerRadius:10
        edgeInsets:nil clipMargin:0 scaleFactor:scale];
}

static void check(double min, double max, double scale, CGSize size, double expected) {
    Class dim = NSClassFromString(@"ActivityUIServices.SizeDimensionRequest");
    Class aperture = NSClassFromString(@"ActivityUIServices.SystemApertureMetricsRequest");
    assert(dim && aperture && NIOriginalApertureInit);
    id<NIDimension> width = (id)[(id<NITestFactory>)[dim alloc] initWithMinimum:min maximum:max];
    assert(NIFixedDimension);
    id<NIDimension> fixed = (__bridge_transfer id)NIFixedDimension(min, (__bridge void *)dim);
    if (min == max) width = fixed;
    id expanded = makeItem(width, scale);
    id leading = makeItem(width, scale);
    id trailing = makeItem(width, scale);
    id minimal = makeItem(width, scale);
    id<NITestAperture> result = (__bridge_transfer id)NIOriginalApertureInit(size, -1.25,
        (__bridge_retained void *)expanded, (__bridge_retained void *)leading,
        (__bridge_retained void *)trailing, (__bridge_retained void *)minimal,
        (__bridge_retained void *)[aperture alloc]);
    id<NIDimension> applied = result.expandedMetricsRequest.widthRequest;
    printf("width %.1f..%.1f scale %.2f -> %.1f..%.1f, rendered %.1f\n",
        min, max, scale, applied.minimum, applied.maximum, applied.minimum * scale);
    BOOL converted = min != max && expected != min;
    assert(applied.minimum == expected && applied.maximum == (min == max || converted ? expected : max));
    assert(applied.type == (converted ? fixed.type : width.type) && result.expandedMetricsRequest.scaleFactor == scale);
    assert(result.compactLeadingMetricsRequest.widthRequest.minimum == min);
    assert(result.compactTrailingMetricsRequest.widthRequest.minimum == min);
    assert(result.minimalMetricsRequest.widthRequest.minimum == min);
    assert(CGSizeEqualToSize(result.obstructionSize, size) && result.obstructionTopMargin == -1.25);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        CGSize size = CGSizeMake(262.5, 50);
        check(374, 374, 0.8, size, atof(argv[1]));
        check(374, 374, 1, size, 374);
        check(374, 408, 0.8, size, 374);
        check(208, 408, 1, size, 208);
        CGSize native = CGSizeMake(210, 40);
        check(208, 408, 1, native, atof(argv[1]) == 374 ? 208 : 408);
        check(208, 408, 1, CGSizeMake(120, 40), 208);
        check(208, 408, 0.8, native, 208);
        check(208, 360, 1, native, 208);
        check(374, 374, 0.8, CGSizeZero, 374);
    }
    return 0;
}
