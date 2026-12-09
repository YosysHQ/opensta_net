# fixups of written SDC files

# Sdc::clear keeps the resistance and voltage of nets of an earlier network, we drop their stale name lines
# and add the hier pin and edge disables write_sdc omits, last for the token order
proc ::ysta::fix_written_sdc {path gzip mode leaf} {
	set in [open $path rb]
	if {$gzip} { zlib push gunzip $in }
	set text [string trimright [read $in] \n]
	close $in
	# -probe goes before the value, see make_path_delay
	set fixed [regsub -all -line { (\S+) (-comment \{)__ysta_probe} $text { -probe \1 \2}]
	set fixed [regsub -all -line {( -probe \S+) -comment \{\}$} $fixed {\1}]
	set kept [lsearch -all -inline -not -glob [split $fixed \n] *__ysta_stale*]
	# -map_hpins writes leaf pins only
	if {!$leaf} {
		foreach item [lsearch -all -inline -exact -index 0 $::ysta::hier_disables $mode] {
			lappend kept "set_disable_timing \[get_pins {[get_full_name [lindex $item 1]]}\]"
		}
	}
	lappend kept {*}[lsort -unique [lmap item [same_sense_disables $mode] { edge_disable_line {*}$item }]]
	if {$kept eq [split $text \n]} return
	set out [open $path wb]
	if {$gzip} { zlib push gzip $out }
	puts $out [join $kept \n]
	close $out
}
# Mark -probe in the comment for fix_written_sdc
if {[catch {rename ::sta::make_path_delay ::sta::ysta_make_path_delay} err]} { error "cannot wrap make_path_delay: $err" }
proc ::sta::make_path_delay {from thrus to min_max ignore_clk_latency break_path delay comment} {
	if {!$break_path} { set comment __ysta_probe$comment }
	::sta::ysta_make_path_delay $from $thrus $to $min_max $ignore_clk_latency $break_path $delay $comment
}
if {[catch {rename ::sta::write_sdc_cmd ::sta::ysta_write_sdc_cmd} err]} { error "cannot wrap write_sdc_cmd: $err" }
proc ::sta::write_sdc_cmd {filename mode leaf compatible digits gzip no_timestamp} {
	set ::ysta::writing_sdc 1
	# a -through hierarchical pin stays one, flatten keeps it, -map_hpins asks for leaf pins
	set ::ysta::hier_pin_names [expr {!$leaf}]
	try {
		::sta::ysta_write_sdc_cmd $filename $mode $leaf $compatible $digits $gzip $no_timestamp
	} finally {
		set ::ysta::writing_sdc 0
		set ::ysta::hier_pin_names 0
	}
	set path [file normalize $filename]
	# an unknown mode writes no file, a device is not read back
	if {![::ysta::mode_exists $mode] || ![file isfile $path]} return
	::ysta::fix_written_sdc $path $gzip $mode $leaf
}
