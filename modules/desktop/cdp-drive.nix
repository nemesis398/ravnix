# cdp-drive on the laptop's PATH, with nodejs and wl-clipboard behind it (the
# package's wrapper). It drives a browser that was started with a debug port;
# a password goes from the clipboard into a page without reaching a transcript.
{ pkgs, ... }:
{
  environment.systemPackages = [ pkgs.ravnix.cdp-drive ];
}
