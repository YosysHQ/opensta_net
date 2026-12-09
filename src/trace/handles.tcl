# stale handles

# a rebuild deletes the commands SWIG never deletes
proc ::ysta::forget_handles {{types {Instance Pin Net Term ExceptionFrom ExceptionThru ExceptionTo Clock Edge Port}}} {
	foreach type $types {
		foreach cmd [info commands ::_*_p_$type] { rename $cmd {} }
	}
}
# we refuse a handle that no getter gave since the rebuild
# old ports stay alive but name nothing
proc ::ysta::check_handles {cmd op} {
	foreach {handle type} [regexp -all -inline {\m_[0-9a-f]+_p_(Clock|Edge|Port)\M} $cmd] {
		if {[info commands ::$handle] ne {}} continue
		set object [dict get {Clock clock Edge {timing edge} Port port} $type]
		error "Error: 2931 a $object handle of an earlier network names no object, get the $object again."
	}
}
# getters crash on freed objects, sta procs pass fresh handles
proc ::ysta::check_script_handles {cmd op} {
	if {[regexp {^::y?sta\M} [uplevel 1 namespace current]]} return
	check_handles $cmd $op
}
