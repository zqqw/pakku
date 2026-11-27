## Provider selection stays deterministic and offline: these cover URL shape,
## candidate normalisation, menu answers and the alias used by dependency
## resolution. No AUR request is made.

import std/[options, unittest]
include ../src/feature/syncinstall

proc escaped(s: string): string = "esc(" & s & ")"

suite "AUR providers":
  test "provider RPC URL":
    check aurProvidersUrl("java-runtime", escaped) ==
      aurUrl & "rpc/?v=5&type=search&by=provides&arg=esc(java-runtime)"

  test "candidate names":
    const response = """{"results":[
      {"Name":"zed"},{"Name":"alpha"},{"Name":"zed"},{"Name":""}
    ]}"""
    check parseAurProviderNames(response) == @["alpha", "zed"]
    check parseAurProviderNames("""{"results":[]}""") == newSeq[string](0)
    check parseAurProviderNames("""{"error":"none"}""") == newSeq[string](0)
    check parseAurProviderNames("not json") == newSeq[string](0)

  test "candidate list is not truncated":
    var names: seq[string]
    var results: seq[string]
    for i in countdown(29, 0):
      let name = "pkg" & $i
      names.add name
      results.add "{\"Name\":\"" & name & "\"}"
    let response = "{\"results\":[" & results.join(",") & "]}"
    check parseAurProviderNames(response) == names.sorted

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

  test "provider selection":
    let many = @["alpha", "beta", "zeta"]
    check pickProvider(many, "2", false, false) == some("beta")
    check pickProvider(many, " 3 ", false, false) == some("zeta")
    check pickProvider(many, "0", false, false).isNone
    check pickProvider(many, "4", false, false).isNone
    check pickProvider(many, "x", false, false).isNone
    check pickProvider(many, "", false, false).isNone
    check pickProvider(many, "", true, false) == some("alpha")
    check pickProvider(many, "", false, true).isNone
    check pickProvider(many, "", true, true) == some("alpha")
    check pickProvider(@["only"], "", false, true) == some("only")

  test "per-run cache":
    let state = newProviderState()
    state.choices["java-runtime"] = some("jdk-openjdk")
    # A cached answer is returned without another RPC call.
    check selectAurProvider(default(Config), state, "java-runtime", false, false) ==
      some("jdk-openjdk")
    check state.choices.hasKey("java-runtime")

  test "provider alias mapping":
    let state = newProviderState()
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
