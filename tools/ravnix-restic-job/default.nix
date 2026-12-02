# ravnix-restic-job: the NAS's maintenance job for the restic repositories,
# copying each host's snapshots to Internxt and pruning both (README.md).
{ buildOdinTool, ... }:
buildOdinTool {
  name = "ravnix-restic-job";
  src = ./.;
  tests = ./tests;
  bench = ./bench;
  # The bench checks a config of no hosts, which starts no program: the
  # bench's PATH holds none (tools/README.md, Known gaps).
  benchArgs = [
    "check"
    "--config"
    "config.json"
  ];
}
