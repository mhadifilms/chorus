// ChorusAudioDriver/Plugin.h
//
// Factory function symbol exported from the bundle. The name here must match
// the value of the CFPlugInFactories key in Info.plist.

#ifndef CHORUS_PLUGIN_H
#define CHORUS_PLUGIN_H

#include <CoreAudio/AudioServerPlugIn.h>

extern "C" void* ChorusAudioDriverFactory(CFAllocatorRef allocator, CFUUIDRef typeUUID);

#endif
