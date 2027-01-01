#!/usr/bin/env bash
set -euo pipefail

export PATH="/foss/tools/bin:/foss/tools/sak:/foss/tools/klayout:$PATH"
export LD_LIBRARY_PATH="/foss/tools/klayout:/foss/tools/ngspice/lib:/foss/tools/iverilog/lib:/foss/tools/openems/lib:/foss/tools/kactus2:/foss/tools/gtkwave/lib/x86_64-linux-gnu:/foss/tools/kepler-formal/lib:/foss/tools/libman/lib:${LD_LIBRARY_PATH:-}"
unset PDK STD_CELL_LIBRARY
export PDK_ROOT="/foss/pdks"

LAYOUT_DIR="/foss/designs/Digital/cim_risc_tpu/layout/cim_risc_core"
cd "$LAYOUT_DIR"

bash ./build_rtl.sh

RUN_TAG="${RUN_TAG:-sky130_core_v12_strict_decode}"
librelane \
  --manual-pdk \
  --pdk-root /foss/pdks \
  -p sky130A \
  -s sky130_fd_sc_hd \
  --run-tag "$RUN_TAG" \
  --overwrite \
  --condensed \
  --hide-progress-bar \
  "$@" config.yaml
