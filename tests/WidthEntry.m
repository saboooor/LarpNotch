#import "LarpNotch.h"

// Linked only into the isolated integration-test library.
__attribute__((constructor))
static void testStart(void) {
    @autoreleasepool {
        NIConfig config = getenv("LARPNOTCH_CONFIG") ? NILaunchConfig(OS_LOG_DEFAULT) : NILoadConfig(@"build/width-test.json", OS_LOG_DEFAULT);
        NIEnableExpandedWidth(config, OS_LOG_DEFAULT);
    }
}
