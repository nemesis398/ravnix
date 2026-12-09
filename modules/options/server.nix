# The server shape, muninn: how the laptop's main terminal reaches it, the
# folders Claude Code's Remote Control works from, and who may deploy to
# it as root.
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  ravnix = import ./types.nix { inherit lib; };
in
{
  options.ravnix.server = {
    sshTarget = mkOption {
      type = ravnix.sshTarget;
      example = "alice@muninn.example.org";
      description = ''
        How ssh reaches muninn outside the main terminal: `[user@]host`
        (host an address or an ssh alias) or `ssh://[user@]host[:port]`.
        A click on Waybar's clock opens `khal interactive` there with it
        (`ssh -t <sshTarget>`, modules/desktop/waybar.nix), and it is the
        target for an ssh of your own. That ssh is your ssh configuration's:
        its agent and its known_hosts, not the key and the host key of
        ravnix.serverAccess. The main terminal key and the main connection
        go to netbirdAddress instead, which reaches muninn from anywhere the
        laptop roams.
      '';
    };

    remoteControlFolders = mkOption {
      type = types.listOf (
        types.submodule {
          options = {
            path = mkOption {
              type = ravnix.absolutePath;
              example = "/home/alice/src/project";
              description = ''
                The folder, a git repository, as an absolute path in a
                string. Its last name names the unit and the environment
                on claude.ai, so it is letters, digits, `.`, `-` and `_`,
                and no two folders share it.
              '';
            };
            worktree = mkOption {
              type = types.bool;
              default = true;
              description = ''
                Whether each session started from the phone gets a git
                worktree of the folder (`--spawn worktree`). Off, sessions
                work in the folder itself. It must be off for
                ravnix.link.vault: the vault is worked in, never in a
                worktree of it, and the module refuses it on there.
              '';
            };
            push = mkOption {
              type = types.nullOr (
                types.submodule {
                  options = {
                    host = mkOption {
                      type = types.strMatching "[A-Za-z0-9][A-Za-z0-9.-]*";
                      example = "git.example.org";
                      description = "The forge's ssh host, as the folder's push URL names it.";
                    };
                    port = mkOption {
                      type = types.port;
                      default = 22;
                      example = 2222;
                      description = "The forge's ssh port.";
                    };
                    user = mkOption {
                      type = types.strMatching "[a-z_][a-z0-9_-]*";
                      default = "git";
                      description = "The forge's ssh user.";
                    };
                    repo = mkOption {
                      type = types.strMatching "[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)+";
                      example = "alice/project";
                      description = "The repository's path on the forge, without `.git`.";
                    };
                  };
                }
              );
              default = null;
              example = {
                host = "git.example.org";
                port = 2222;
                repo = "alice/project";
              };
              description = ''
                The repository the folder's sessions push to over ssh, if
                any. The folder's unit then gets a deploy key of its own,
                made on the host under
                ~/.local/state/ravnix-deploy-keys/<last name>/, and its git
                offers that key to this repository alone
                (modules/workbench/remote-control.nix); the public keys are
                listed in
                ~/.local/state/ravnix-deploy-keys/.deploy-keys.pub, to be
                registered as write deploy keys on the forge. Null: the
                unit's git pushes nowhere over ssh.
              '';
            };
          };
        }
      );
      default = [ ];
      example = [
        { path = "/home/alice/src/project"; }
        {
          path = "/home/alice/notes";
          worktree = false;
        }
      ];
      description = ''
        The folders that Claude Code's Remote Control works from on muninn,
        one user unit each (modules/workbench/remote-control.nix). The first
        is the unit `claude-remote-control`, named by the host on claude.ai,
        as the one folder of the former remoteControlDir was; each other is
        `claude-remote-control-<last name>`, named `<host>-<last name>`.
        Reordering the list therefore restarts units and renames
        environments. Empty leaves Remote Control off.
      '';
    };

    netbirdAddress = mkOption {
      type = ravnix.address;
      example = "198.51.100.20";
      description = ''
        muninn's address in your NetBird network, which reaches it from
        anywhere the laptop roams: the main terminal key opens herdr there,
        and the main connection forwards the glue's sockets to it
        (modules/glue/terminal.nix). The bare address, without the `/16` that
        `netbird status` prints after it.
      '';
    };

    deployKeys = mkOption {
      type = types.listOf ravnix.sshPublicKey;
      default = [ ];
      example = [
        "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tExampleOnly deploy@laptop"
      ];
      description = ''
        The public keys that may log in to muninn as root over ssh, to
        deploy (`nixos-rebuild switch --target-host root@muninn`), each as
        one line of its .pub file, without options: ravnix puts
        `from=` (the addresses of deployFrom) and `restrict` in front of
        each. Keys of root's own, never one the account logs in or signs
        with, and never one an agent on muninn holds: a key on a security
        key made with its PIN (`ssh-keygen -t ed25519-sk -O
        verify-required`), which takes a touch and the PIN for each login,
        or a key that stays on the deploying machine. A security key's line
        gets `verify-required` too, so one made without the flag does not
        log in. Empty, root takes no key at all.
      '';
    };

    deployFrom = mkOption {
      type = types.listOf ravnix.ipAddress;
      default = [ ];
      example = [ "198.51.100.10" ];
      description = ''
        The addresses a deploy may come from, as muninn sees them: the
        deploying machine's address in your NetBird network, or on muninn's
        own network. Each a bare IPv4 or IPv6 address, no name and no
        network. A deploy key works from these addresses alone, so it is
        no good from muninn itself or through a hop over another host.
        Needed as soon as deployKeys holds a key.
      '';
    };

    proxmoxUpdate = mkOption {
      type = types.nullOr (
        types.submodule {
          options = {
            alias = mkOption {
              type = types.strMatching "[A-Za-z0-9][A-Za-z0-9._-]*";
              default = "proxmox-update";
              description = "The ssh alias on muninn, `ssh <alias>`, that runs the update.";
            };
            hostName = mkOption {
              type = ravnix.address;
              example = "192.0.2.40";
              description = "The Proxmox node the update runs on.";
            };
            user = mkOption {
              type = types.strMatching "[a-z_][a-z0-9_-]*";
              default = "root";
              description = "The node's user whose authorized_keys holds the key with its forced command.";
            };
            publicKey = mkOption {
              type = ravnix.sshPublicKey;
              example = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnly update@muninn";
              description = ''
                The public half of the dedicated key, one line of its .pub
                file. The private half is an SSH key item of your vault,
                which rbw's agent serves while it is unlocked.
              '';
            };
          };
        }
      );
      default = null;
      description = ''
        The way muninn's tools are meant to reach a Proxmox node: a
        dedicated key, which muninn's ssh offers to that node alone (`ssh
        <alias>`, and no other key of the agent). The node takes it only
        with a forced command, `command="<the update script>",restrict
        <key>` in that user's authorized_keys, so this key runs the script
        and nothing else. It is not the only way: rbw's agent on muninn
        serves every SSH key of the vault, the nodes' root keys among them,
        so while the vault is unlocked any agent there can log in to a node
        as root wherever the network lets muninn reach it. That is an
        accepted known gap (modules/workbench/ssh-agent.nix, the workbench
        README). The node's line and the script are the node's own: ravnix
        does not configure the node. Null: no such block.
      '';
    };
  };

  config.assertions = [
    {
      assertion = config.ravnix.server.deployKeys == [ ] || config.ravnix.server.deployFrom != [ ];
      message = "ravnix.server.deployKeys holds a key, but ravnix.server.deployFrom names no address to deploy from, so the key would open root from nowhere. Add the deploying machine's address to ravnix.server.deployFrom.";
    }
  ];
}
