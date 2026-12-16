//
//  worse_query_legacy.h
//  玻璃助手 hotd0g migration
//
//  Standalone copy of the upstream worse_query backend (Taj C, GPL-3.0-or-later)
//  kept only as a fallback for paths the hotd0g routes refuse.
//

#ifndef worse_query_legacy_h
#define worse_query_legacy_h

#import <Foundation/Foundation.h>
#include <stdint.h>
#include <stdbool.h>

int64_t worse_query_legacy(NSString *target, NSString *group, bool alt_flags, bool create_dir);
void worse_query_legacy_release(int64_t handle);

#endif /* worse_query_legacy_h */
