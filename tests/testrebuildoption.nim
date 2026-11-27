import std/[options, sequtils, sugar, unittest]
import ../src/[args, pacman]

## Covers the sync-install plumbing for `--rebuild`: it must be a long-only
## extension in the sync option group, and the argument list handed to pacman
## must not contain it.

proc parseSync(args: seq[string]): seq[Argument] =
  splitArgs(args, optionsWithParameter,
    (operations.map(o => o.pair.long) & allOptions.map(o => o.pair.long))
      .deduplicate)

proc forwardedPacmanArgs(args: seq[Argument]): seq[string] =
  ## Mirrors handleSyncInstall's extension filter without running pacman.
  let forPacman = args.filterExtensions(true, true,
    commonOptions, transactionOptions, upgradeOptions, syncOptions)
  collect(newSeq):
    for arg in forPacman:
      for word in arg.collectArg:
        word

suite "--rebuild sync extension":
  test "is a long sync-install extension":
    let args = parseSync(@["-S", "--rebuild", "foo"])
    let syncArgs = args.removeMatchOptions(commonOptions, transactionOptions,
      upgradeOptions)
    let extensionArgs = args.filterExtensions(false, false,
      commonOptions, transactionOptions, upgradeOptions)

    check args.check(%%%"rebuild")
    check syncArgs.checkOpGroup(OpGroup.syncInstall)
    check extensionArgs.check(%%%"rebuild")

    let rebuildArg = args.filterIt(it.matchOption(%%%"rebuild"))[0]
    check rebuildArg.isLong
    check rebuildArg.key == "rebuild"

  test "does not reach pacman":
    let args = parseSync(@["-S", "--rebuild", "foo"])
    check forwardedPacmanArgs(args) == @["-S", "foo"]

  test "conflicts with sync info":
    let args = parseSync(@["-Si", "--rebuild", "foo"])
    check args.checkConflicts(syncConflictingOptions) == some(("rebuild", "info"))
    check parseSync(@["-S", "--rebuild", "foo"])
      .checkConflicts(syncConflictingOptions).isNone
