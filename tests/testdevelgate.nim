import std/[options, sets, tables, unittest]
include ../src/feature/syncinstall

## The devel upgrade decision is packaging age, not version order: a devel
## version ends in a commit hash, so `vercmp` turns a content identifier into a
## fake chronology and an offer that a rebuild cannot satisfy repeats forever.
## These cases pin the replacement rule (#47).

suite "devel packaging gate":
  test "packaging changed after the build offers a rebuild":
    check aurInfoChanged(some(100'i64), 50, 0)

  test "packaging older than the build offers nothing":
    check not aurInfoChanged(some(50'i64), 100, 0)

  test "equal timestamps offer nothing":
    check not aurInfoChanged(some(100'i64), 100, 0)

  test "the later of build and install time is the reference":
    # A rebuild installs after building, so the install date advances even when
    # the packaged build date does not.
    check not aurInfoChanged(some(100'i64), 10, 200)
    check not aurInfoChanged(some(150'i64), 10, 200)
    check aurInfoChanged(some(250'i64), 10, 200)

  test "a pinned build date cannot keep the gate true forever":
    # Reproducible builds pin %BUILDDATE% to SOURCE_DATE_EPOCH. Without the
    # install date the gate would stay true for every later sysupgrade.
    check aurInfoChanged(some(1000'i64), 10, 0)
    check not aurInfoChanged(some(1000'i64), 10, 2000)

  test "missing timestamps never offer":
    check not aurInfoChanged(none(int64), 100, 200)
    check not aurInfoChanged(some(100'i64), 0, 0)

  test "an install date alone is enough to decide":
    check aurInfoChanged(some(100'i64), 0, 50)
    check not aurInfoChanged(some(100'i64), 0, 150)

suite "devel candidates":
  var cfg = default(Config)
  cfg.develSuffixes = @["git", "svn", "hg", "bzr", "cvs", "darcs",
    "always", "fossil", "nightly", "insiders-bin"]

  test "configured vcs suffixes are candidates":
    for name in ["rmlint-git", "foo-svn", "foo-hg", "foo-bzr", "foo-cvs",
        "foo-nightly", "foo-insiders-bin", "foo-always-x"]:
      check cfg.hasDevelSuffix(name)

  test "other names keep the version comparison":
    for name in ["rmlint", "git", "foo-git-bin", "foo-github", "btrfs-progs"]:
      check not cfg.hasDevelSuffix(name)

suite "devel upgrade decision":
  let source = DevelGitSource(url: "https://example.org/a.git",
    branch: none(string))

  proc installedAt(buildDate, installDate: int64): Installed =
    Installed(name: "foo-git", version: "r1.abcdef-1",
      buildDate: buildDate, installDate: installDate)

  proc rpcInfo(lastModified: Option[int64]): RpcPackageInfo =
    var info: RpcPackageInfo
    info.repo = "aur"
    info.base = "foo-git"
    info.name = "foo-git"
    info.version = "r1.abcdef-1"
    info.lastModified = lastModified
    info

  proc ledger(lastModified: int64; commit: string): DevelStateData =
    result = initOrderedTable[string, DevelStateEntry]()
    result["foo-git"] = DevelStateEntry(lastModified: lastModified,
      sources: @[SavedGitRef(source: source, commit: commit)])

  let observedGitRefs = @[GitRefAnswer(source: source, commit: some("ffffffff"))]

  test "no record: packaging age decides and the offer says rebuild":
    let (needed, displayToken) = develUpgradeNeeded(rpcInfo(some(100'i64)), installedAt(50, 60),
      false, initOrderedTable[string, DevelStateEntry](), [])
    check needed
    check displayToken == some("rebuild")

  test "no record and packaging older than the install: nothing":
    let (needed, displayToken) = develUpgradeNeeded(rpcInfo(some(10'i64)), installedAt(50, 60),
      false, initOrderedTable[string, DevelStateEntry](), [])
    check not needed
    check displayToken.isNone

  test "record, unchanged packaging and ref: nothing":
    let (needed, displayToken) = develUpgradeNeeded(rpcInfo(some(100'i64)), installedAt(50, 60),
      true, ledger(100, "ffffffff"), observedGitRefs)
    check not needed
    check displayToken.isNone

  test "record and a moved ref with ref checks: latest-commit":
    let (needed, displayToken) = develUpgradeNeeded(rpcInfo(some(100'i64)), installedAt(50, 60),
      true, ledger(100, "aaaaaaaa"), observedGitRefs)
    check needed
    check displayToken == some("latest-commit")

  test "a moved ref without ref checks decides on packaging alone":
    let (needed, displayToken) = develUpgradeNeeded(rpcInfo(some(100'i64)), installedAt(50, 60),
      false, ledger(100, "aaaaaaaa"), observedGitRefs)
    check not needed
    check displayToken.isNone

  test "packaging drift beats an unchanged ref, and says rebuild":
    let (needed, displayToken) = develUpgradeNeeded(rpcInfo(some(200'i64)), installedAt(50, 60),
      true, ledger(100, "ffffffff"), observedGitRefs)
    check needed
    check displayToken == some("rebuild")

suite "devel candidate evidence":
  let source = DevelGitSource(url: "https://example.org/a.git", branch: none(string))
  var cfg = default(Config)
  cfg.develSuffixes = @["git", "svn"]
  var db = initOrderedTable[string, DevelStateEntry]()
  db["foo-bin"] = DevelStateEntry(lastModified: 100, sources: @[])
  db["tracked-bin"] = DevelStateEntry(lastModified: 100,
    sources: @[SavedGitRef(source: source, commit: "abcdef")])
  let trackedBases = savedRefBases(db)

  test "only saved refs are tracked bases":
    check "tracked-bin" in trackedBases
    check "foo-bin" notin trackedBases

  test "a suffix is enough without state":
    check cfg.hasDevelEvidence("foo-git", "foo-git", trackedBases)

  test "a zero-source record is not evidence for an ordinary name":
    check not cfg.hasDevelEvidence("foo-bin", "foo-bin", trackedBases)

  test "saved git sources are evidence for an ordinary name":
    check cfg.hasDevelEvidence("tracked-bin", "tracked-bin", trackedBases)

  test "an unrecorded ordinary name keeps the version rule":
    check not cfg.hasDevelEvidence("foo-beta", "foo-beta", trackedBases)

suite "devel probe evidence":
  var cfg = default(Config)
  cfg.develSuffixes = @["git"]
  let source = DevelGitSource(url: "https://example.org/a.git", branch: none(string))

  proc info(name: string): PackageInfo =
    var pkg = default(PackageInfo)
    pkg.rpc.name = name
    pkg

  test "a name, a record, or live refs justify a probe":
    check needsDevelProbe(cfg, @[info("foo-git")], false, [])
    check needsDevelProbe(cfg, @[info("foo-bin")], true, [])
    check needsDevelProbe(cfg, @[info("foo-bin")], false, @[source])

  test "pkgver alone does not probe an ordinary name":
    check not needsDevelProbe(cfg, @[info("foo-bin")], false, [])
