// The age of the rescue system on the laptop's second disk
// (hosts/rescue/default.nix). An update of the hosts does not renew it.
package ravnix_update

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"

RESCUE_MAX_AGE :: 90 * 24 * 60 * 60

// rescue_note is the line that says the installed rescue system is older than
// 90 days, "" when it is not or when this host never installed one. stamp is
// the file that holds the time of the installation in Unix seconds.
rescue_note :: proc(stamp: string, now: time.Time) -> string {
	data, err := os.read_entire_file(stamp, context.temp_allocator)
	if err == .Not_Exist {
		return ""
	}
	if err != nil {
		return fmt.tprintf("ravnix-update: cannot read %s, the age of the rescue system: %s\n", stamp, os.error_string(err))
	}
	text := strings.trim_space(string(data))
	installed, ok := strconv.parse_i64_of_base(text, 10)
	age := time.time_to_unix(now) - installed
	if !ok || len(text) > 18 || installed <= 0 || age < 0 {
		return fmt.tprintf("ravnix-update: %s holds no valid date; update-rescue installs the rescue system again\n", stamp)
	}
	if age <= RESCUE_MAX_AGE {
		return ""
	}
	return fmt.tprintf("ravnix-update: the rescue system is %d days old; update-rescue renews it\n", age / (24 * 60 * 60))
}
