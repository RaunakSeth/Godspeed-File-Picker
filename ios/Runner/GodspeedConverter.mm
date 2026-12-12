#import "GodspeedConverter.h"
#include "../../native/model_converter.h"

@implementation GodspeedConverter
+ (NSString *)convertInput:(NSString *)input output:(NSString *)output {
    const auto error = godspeed::convert(input.fileSystemRepresentation,
        output.fileSystemRepresentation, aiImportFileEx, aiExportScene,
        aiReleaseImport, aiGetErrorString);
    if (error.empty()) return nil;
    return [NSString stringWithUTF8String:error.c_str()] ?: @"Model conversion failed.";
}
@end
