// The age of the rescue system on the laptop's second disk
// (hosts/rescue/default.nix). An update of the hosts does not renew it.
package ravnix_update

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"

RESCUE_MAX_AGE :: 90 * 24 * 60 * 60

// What installs it, and where the instructions are.
RESCUE_HOW :: "ravnix-second-disk install-rescue (tools/ravnix-rescue/README.md in ravnix)"

// rescue_note is the line that says the installed rescue system is older than
// 90 days, or that the second disk has none. It is "" when there is nothing to
// say, as on a host without a second disk. stamp is the file that holds the
// time of the installation in Unix seconds.
rescue_note :: proc(stamp: string, second_disk: bool, now: time.Time) -> string {
	data, err := os.read_entire_file(stamp, context.temp_allocator)
	if err == .Not_Exist {
		if !second_disk {
			return ""
		}
		return "ravnix-update: no rescue system is installed on the second disk; " + RESCUE_HOW + " installs one\n"
	}
	if err != nil {
		return fmt.tprintf("ravnix-update: cannot read %s, the age of the rescue system: %s\n", stamp, os.error_string(err))
	}
	text := strings.trim_space(string(data))
	installed, ok := strconv.parse_i64_of_base(text, 10)
	age := time.time_to_unix(now) - installed
	if !ok || len(text) > 18 || installed <= 0 || age < 0 {
		return fmt.tprintf("ravnix-update: %s holds no valid date; " + RESCUE_HOW + " installs the rescue system again\n", stamp)
	}
	if age <= RESCUE_MAX_AGE {
		return ""
	}
	return fmt.tprintf("ravnix-update: the rescue system is %d days old; " + RESCUE_HOW + " renews it\n", age / (24 * 60 * 60))
}
