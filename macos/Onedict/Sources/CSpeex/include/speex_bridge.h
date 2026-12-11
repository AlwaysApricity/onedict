//
//  speex_bridge.h
//  CSpeex
//
//  Umbrella header for the vendored libogg + libspeex decoder. Swift imports
//  this module as `CSpeex` (see module.modulemap).
//
//  Only the decode side of Speex is exposed; the encoder is compiled but unused.
//

#ifndef OD_SPEEX_BRIDGE_H
#define OD_SPEEX_BRIDGE_H

#include "ogg/ogg.h"

#include "speex/speex.h"
#include "speex/speex_bits.h"
#include "speex/speex_callbacks.h"
#include "speex/speex_header.h"
#include "speex/speex_stereo.h"

#include "speex_shim.h"

#endif /* OD_SPEEX_BRIDGE_H */
