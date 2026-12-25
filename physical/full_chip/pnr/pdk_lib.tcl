# Newer iic-osic-tools images ship the PDK timing libraries as .lib.gz only, older ones as .lib.
# read_liberty opens both, so return whichever file exists.
proc pdk_lib {path} {
    foreach f [list $path $path.gz] {
        if {[file exists $f]} { return $f }
    }
    puts "ERROR: timing library not found: $path (or .gz)"
    exit 1
}
