## These tests keep provider selection deterministic and offline. They cover
## the RPC URL, candidate cleanup, menu answers, and the alias used during
## dependency resolution. No AUR request is made.

import std/[options, unittest]
include ../src/feature/syncinstall

suite "AUR providers":
  test "provider RPC URL":
    check aurProviderSearchUrl("java-runtime") ==
      aurUrl & "rpc/?v=5&type=search&by=provides&arg=java-runtime"

  test "candidate names":
    const response = """{"results":[
      {"Name":"zed","Version":"1"},
      {"Name":"alpha","Version":"1"},
      {"Name":"zed","Version":"1"},
      {"Name":"","Version":"1"}
    ]}"""
    check parseAurProviderNames(response) == some(@["alpha", "zed"])
    check parseAurProviderNames("""{"results":[]}""") == some(newSeq[string]())
    check parseAurProviderNames("""{"error":"none"}""").isNone
    check parseAurProviderNames("not json").isNone
    check parseAurProviderNames("""{"results":[{"Version":"1"}]}""") ==
      some(newSeq[string]())

  test "candidate list is not truncated":
    var names: seq[string]
    var results: seq[string]
    for i in countdown(29, 0):
      let name = "pkg" & $i
      names.add name
      results.add "{\"Name\":\"" & name & "\",\"Version\":\"1\"}"
    let response = "{\"results\":[" & results.join(",") & "]}"
    check parseAurProviderNames(response) == some(names.sorted)

  test "constrained explicit target has no provider fallback":
    let constrainedRef: PackageReference =
      ("zoom", none(string), some((ConstraintOperation.eq, "1.0", false)))
    let constrained: SyncPackageTarget =
      ((constrainedRef, none(string), none(string)), newSeq[SyncFoundInfo](0))
    check not canFallbackToAurProvider(constrained, "aur")
    let plainRef: PackageReference =
      ("zoom", none(string), none(VersionConstraint))
    let plain: SyncPackageTarget =
      ((plainRef, none(string), none(string)), newSeq[SyncFoundInfo](0))
    check canFallbackToAurProvider(plain, "aur")

  test "provider order":
    let many = @["alpha", "beta", "zeta"]
    check orderProviderCandidates(many, "2", false, false) ==
      @["beta", "alpha", "zeta"]
    check orderProviderCandidates(many, " 3 ", false, false) ==
      @["zeta", "alpha", "beta"]
    check orderProviderCandidates(many, "0", false, false).len == 0
    check orderProviderCandidates(many, "4", false, false).len == 0
    check orderProviderCandidates(many, "x", false, false).len == 0
    check orderProviderCandidates(many, "", false, false).len == 0
    check orderProviderCandidates(many, "", true, false) ==
      @["alpha", "beta", "zeta"]
    check orderProviderCandidates(many, "", false, true).len == 0
    check orderProviderCandidates(@["only"], "", false, true) == @["only"]

  test "per-run cache":
    let state = ProviderState()
    state.choices["java-runtime"] = @["jdk-openjdk", "jdk-temurin"]
    check providerCandidates(default(Config), state, "java-runtime", false, false) ==
      @["jdk-openjdk", "jdk-temurin"]
    check state.choices.len == 1

  test "provider candidate matching":
    var provider = default(PackageInfo)
    provider.rpc.name = "jdk-openjdk"
    provider.rpc.version = "21-1"
    provider.provides = @[("java-runtime", none(string),
      some((ConstraintOperation.eq, "21", false)))]
    let ge21 = ("java-runtime", none(string),
      some((ConstraintOperation.ge, "21", false)))
    let ge22 = ("java-runtime", none(string),
      some((ConstraintOperation.ge, "22", false)))
    let matched = providerSatisfyResult("jdk-openjdk", some(provider), ge21, true)
    check matched.isSome
    check matched.unsafeGet.name == "jdk-openjdk"
    check matched.unsafeGet.buildPkgInfo.isSome
    check providerSatisfyResult("jdk-openjdk", none(PackageInfo), ge21, true).isNone
    check providerSatisfyResult("jdk-openjdk", some(provider), ge22, true).isNone

  test "provider alias mapping":
    let state = ProviderState()
    let original = ("java-runtime", none(string),
      some((ConstraintOperation.ge, "21", false)))
    state.aliases[original] = "jdk-openjdk"
    var provider = default(PackageInfo)
    provider.rpc.name = "jdk-openjdk"
    provider.rpc.version = "21-1"
    provider.provides = @[("java-runtime", none(string),
      some((ConstraintOperation.eq, "21", false)))]
    let satisfied = aliasSatisfyResults(state, @[provider])
    check satisfied[original].name == "jdk-openjdk"
    check satisfied[original].buildPkgInfo.isSome
    check satisfiesReference(original, provider, true)
    check not satisfiesReference(
      ("other", none(string), none(VersionConstraint)), provider, true)

  test "provider alias rewriting":
    let state = ProviderState()
    let original = ("java-runtime", none(string), none(VersionConstraint))
    let choice = ProviderChoice(reference: original, provider: "jdk-temurin")
    var targets: seq[SyncPackageTarget] = @[
      ((original, none(string), none(string)), newSeq[SyncFoundInfo](0))]
    applyProviderAliases(state, @[choice], @["jdk-temurin"].toHashSet, targets)
    check state.aliases[original] == "jdk-temurin"
    check targets[0].target.reference.name == "jdk-temurin"
