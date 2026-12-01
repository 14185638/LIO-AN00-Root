/*
 * Target selection.
 *
 * The Makefile passes -DTARGET_CONFIG_H="targets/<PROJECT>/target.h", so
 * `make PROJECT=LIO-AN00` picks up that target's header.  The Windows
 * build_all.bat does not pass it (cmd quoting), hence the LIO-AL00 fallback.
 */
#ifdef TARGET_CONFIG_H
#include TARGET_CONFIG_H
#else
#include "targets/LIO-AL00/target.h"
#endif
