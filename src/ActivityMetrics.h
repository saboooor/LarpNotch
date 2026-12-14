#import <Foundation/Foundation.h>

// The Swift initializing entry point takes an allocated object in swiftself.
// Opaque pointers keep ARC from consuming or retaining transferred arguments.
#define NI_SWIFT __attribute__((swiftcall))
#define NI_METRIC_ARGS CGSize obstruction, double margin, void *expanded, void *leading, \
    void *trailing, void *minimal, void *selfObject __attribute__((swift_context))

extern void *NI_SWIFT NIOriginalApertureInit(NI_METRIC_ARGS)
    __asm__("_$s18ActivityUIServices28SystemApertureMetricsRequestC15obstructionSize0G9TopMargin08expandedeF0014compactLeadingeF00l8TrailingeF007minimaleF0ACSo6CGSizeV_12CoreGraphics7CGFloatVAA0a4ItemeF0CA3Ptcfc")
    __attribute__((weak_import));

// Signatures checked against the local Objective-C runtime in reports/metrics-methods.txt.
@protocol NIDimension <NSObject>
- (double)minimum;
- (double)maximum;
- (NSInteger)type;
- (instancetype)initWithMinimum:(double)minimum maximum:(double)maximum type:(NSInteger)type;
@end
@protocol NIActivityItem <NSObject>
- (double)scaleFactor;
- (id<NIDimension>)widthRequest;
- (void)setWidthRequest:(id<NIDimension>)request;
@end

// This is the same fixed dimension factory MenuBarAgent calls for widths.
extern void *NI_SWIFT NIFixedDimension(double value, void *metadata __attribute__((swift_context)))
    __asm__("_$s18ActivityUIServices20SizeDimensionRequestC5fixedyAC12CoreGraphics7CGFloatVFZTj")
    __attribute__((weak_import));
