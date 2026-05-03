// ChorusAudioDriver/DriftCompensator.cpp
//
// The DriftCompensator is header-only. This TU exists as a linker anchor so
// xcodegen has something to compile into the bundle's archive.
//
// Keep one static no-op here so the symbol doesn't get GC'd.

#include "DriftCompensator.h"

namespace chorus {

// Non-inline anchor to give the TU a real symbol. Kept deliberately trivial.
extern "C" void chorus_drift_compensator_anchor() {}

} // namespace chorus
