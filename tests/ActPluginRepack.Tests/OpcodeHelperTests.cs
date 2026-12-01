namespace ActPluginRepack.Tests;

// opcodediff 대응표 / Machina opcode 원문 고치기 / 배포 설명의 링크
public class OpcodeDiffTests
{
    // 통합 지역 opcode 맞추기의 기준: 통합 지역 가운데 게임 버전이 가장 새 것, 같으면 글로벌 먼저. 대만·버전 모름은 기준이 아니다
    [Fact]
    public void UnifyLeadIsTheNewestUnifiedRegion()
    {
        ResolvedOpcodes R(Region region, string? version) => new(region, version, new OpcodeSet(region.Name, []));
        Assert.Equal(Region.Global, OpcodeCollector.UnifyLead([R(Region.Korean, "2026.11.03.0000.0000"), R(Region.Global, "2026.11.25.0000.0000"),
                                                               R(Region.TraditionalChinese, "2026.12.01.0000.0000")])!.Region);
        Assert.Equal(Region.Global, OpcodeCollector.UnifyLead([R(Region.Korean, "2026.11.25.0000.0000"), R(Region.Global, "2026.11.25.0000.0000")])!.Region);
        Assert.Equal(Region.Korean, OpcodeCollector.UnifyLead([R(Region.Korean, "2026.11.25.0000.0000"), R(Region.SimplifiedChinese, null)])!.Region);
        Assert.Null(OpcodeCollector.UnifyLead([R(Region.TraditionalChinese, "2026.12.01.0000.0000")]));
        // 한국 전용 중간 패치(끝자리만 다름)는 같은 빌드 — 한국을 더 새 것으로 보고 글로벌을 덮지 않는다
        Assert.Equal(Region.Global, OpcodeCollector.UnifyLead([R(Region.Korean, "2026.11.03.0000.0001"), R(Region.Global, "2026.11.03.0000.0000")])!.Region);
    }

    // 맞춘 지역의 출처 이름: 보충 표시는 맨 뒤에 그대로 남고, 되돌려 나눌 수 있다
    [Fact]
    public void UnifiedSourceKeepsFilledMark()
    {
        string s = OpcodeSet.WithUnified(OpcodeSet.WithFilled("IDA global", true), "글로벌 7.58h");
        Assert.Equal("IDA global (글로벌 7.58h 값) +보충", s);
        var (unfilled, filled) = OpcodeSet.SplitFilled(s);
        Assert.True(filled);
        Assert.Equal(("IDA global", "글로벌 7.58h"), OpcodeSet.SplitUnified(unfilled));
        Assert.Equal(("Yarukon CN_2026.11.03", (string?)null), OpcodeSet.SplitUnified("Yarukon CN_2026.11.03"));
    }

    [Fact]
    public void UsesOnlyOneToOneEntries()
    {
        var map = OpcodeSources.ParseDiff("""
            [
              { "old": ["0x346"], "new": ["0x89"] },
              { "old": ["0x100", "0x101"], "new": ["0x200"] },
              { "old": ["0x300"], "new": ["0x400", "0x401"] },
              { "old": [], "new": ["0x500"] },
              { "old": ["1C3"], "new": ["0X1d4"] }
            ]
            """, "test");
        Assert.Equal(new Dictionary<int, int> { [0x346] = 0x89, [0x1C3] = 0x1D4 }, map);
    }

    [Theory]
    [InlineData("not json")]
    [InlineData("""{ "old": ["0x1"], "new": ["0x2"] }""")]   // 배열이 아님
    [InlineData("""[ { "old": ["0x1"] } ]""")]                // new 없음
    [InlineData("""[ { "old": ["zz"], "new": ["0x2"] } ]""")] // 16진수 아님
    [InlineData("""[ { "old": [1], "new": ["0x2"] } ]""")]    // 문자열 아님
    public void MalformedInputIsToolException(string json)
    {
        var ex = Assert.Throws<ToolException>(() => OpcodeSources.ParseDiff(json, "opcodediff 7.57"));
        Assert.Contains("opcodediff 7.57", ex.Message);
    }

    [Fact]
    public void HugeValueIsToolException() =>
        Assert.Throws<ToolException>(() => OpcodeSources.ParseDiff("""[ { "old": ["0x1FFFFFFFF"], "new": ["0x2"] } ]""", "test"));

    [Fact]
    public void NullValueIsToolException() =>
        Assert.Throws<ToolException>(() => OpcodeSources.ParseDiff("""[ { "old": [null], "new": ["0x2"] } ]""", "test"));
}

public class MachinaOpcodesApplyTests
{
    [Fact]
    public void KeepsLfAndCountsOnlyRealChanges()
    {
        var merge = MachinaOpcodes.Apply("ActorCast|1c3\nEffect|2A0\n\nNpcSpawn|100", new()
        {
            ["ActorCast"] = 0x1C3,   // 대소문자만 다른 같은 값 -> 바뀐 것 아님 (표기는 대문자로)
            ["Effect"] = 0x2A1,
            ["NpcSpawn"] = 0x101,
            ["Unused"] = 0x999,      // 베이스에 없는 이름은 넣지 않는다
        });
        Assert.Equal("ActorCast|1C3\nEffect|2A1\n\nNpcSpawn|101", merge.Text);
        Assert.Equal(2, merge.Changed);
        Assert.Empty(merge.Missing);
    }

    [Fact]
    public void BomOnFirstLineIsKeptAndNameStillMatches()
    {
        var merge = MachinaOpcodes.Apply("﻿ActorCast|196\r\nEffect|2A0\r\n", new() { ["ActorCast"] = 0x197 });
        Assert.Equal("﻿ActorCast|197\r\nEffect|2A0\r\n", merge.Text);
        Assert.Equal(1, merge.Changed);
        Assert.Equal(["Effect"], merge.Missing);
    }

    [Fact]
    public void ParseReadsWhatApplyWrites()
    {
        var merge = MachinaOpcodes.Apply("﻿A|1\r\nB|2\r\n", new() { ["A"] = 0xABC, ["B"] = 0 });
        Assert.Equal(new Dictionary<string, int> { ["A"] = 0xABC, ["B"] = 0 }, MachinaOpcodes.Parse(merge.Text, "test"));
    }
}

public class HotfixLinkTests
{
    [Fact]
    public void PatchTagOfNothingIsNull() =>
        Assert.Null(HotfixPackage.PatchTag(new Dictionary<string, string>(), null, _ => throw new InvalidOperationException())); // 대응표를 읽지 않음

    // 패치 번호는 가장 앞선 지역(글로벌) 하나로만: 글로벌 버전이 대응표에 없으면 한국 번호로 넘어가지 않는다 (7.58h 글로벌만 먼저 패치된 날
    // 한국의 7.58 을 붙여 이미 올린 릴리스와 겹쳤다). 한국 전용 중간 패치는 글로벌 번호로
    [Theory]
    [InlineData("2026.11.25.0000.0000", "2026.11.03.0000.0000", null)]     // 글로벌 7.58h 가 아직 대응표에 없음
    [InlineData("2026.11.03.0000.0000", "2026.11.20.0000.0000", "7.58")]   // 한국 전용 중간 패치
    [InlineData(null, "2026.11.03.0000.0000", "7.58")]                    // 글로벌 클라이언트 없음
    public void PatchTagUsesTheLeadingRegionOnly(string? global, string korean, string? expected)
    {
        var table = new Dictionary<string, string> { ["2026.11.03.0000.0000"] = "7.58" };
        var versions = new Dictionary<string, string> { [Region.Korean.Name] = korean };
        if (global != null) versions[Region.Global.Name] = global;
        Assert.Equal(expected, HotfixPackage.PatchTag(versions, null, v => table.GetValueOrDefault(v)));
    }

    // 통합 지역 opcode 맞추기를 했으면 그 기준 버전이 패치 번호 (설치된 글로벌이 없어 한국 7.58 만 있어도 7.58h 값을 넣은 패치본).
    // 중국·대만만 있으면 opcode 가 통합인 중국을 먼저
    [Fact]
    public void PatchTagPrefersUnifiedVersionAndUnifiedRegions()
    {
        var table = new Dictionary<string, string> { ["2026.11.03.0000.0000"] = "7.58", ["2026.11.25.0000.0000"] = "7.58h" };
        string? Retail(string v) => table.GetValueOrDefault(v);
        var korean = new Dictionary<string, string> { [Region.Korean.Name] = "2026.11.03.0000.0000" };
        Assert.Equal("7.58h", HotfixPackage.PatchTag(korean, "2026.11.25.0000.0000", Retail));
        Assert.Null(HotfixPackage.PatchTag(korean, "2026.12.01.0000.0000", Retail)); // 기준 버전이 대응표에 없으면 직접 받음
        var cnTc = new Dictionary<string, string>
        {
            [Region.TraditionalChinese.Name] = "2026.11.05.0000.0000", [Region.SimplifiedChinese.Name] = "2026.11.03.0000.0000",
        };
        Assert.Equal("7.58", HotfixPackage.PatchTag(cnTc, null, Retail));
    }

    [Theory]
    [InlineData("IDA korean 2026.10.06", "IDA 직접 추출 ([finder](https://github.com/Yarukon/FFXIVNetworkOpcodes))")]
    [InlineData("Yarukon", "Yarukon")]                                         // 폴더 없으면 링크 없이
    [InlineData("opcodediff", "opcodediff")]
    [InlineData("수동 입력", "수동 입력")]                                      // 모르는 출처는 그대로
    [InlineData("수동 입력 +보충", "수동 입력 (빠진 항목은 다른 출처로 보충)")]
    [InlineData("Yarukon CN_2026 10", "[Yarukon CN_2026](https://github.com/Yarukon/FFXIVNetworkOpcodes/tree/master/output/CN_2026)")]
    // 통합 지역 opcode 맞추기로 넣은 다른 지역의 값 (보충 표시는 그 뒤)
    [InlineData("opcodediff 7.58h (글로벌 7.58h 값)",
                "[opcodediff 7.58h](https://github.com/xivdev/opcodediff/blob/master/diffs/7.58h.diff.json), 글로벌 7.58h 값을 미리 넣음")]
    [InlineData("수동 입력 (글로벌 7.58h 값) +보충", "수동 입력, 글로벌 7.58h 값을 미리 넣음 (빠진 항목은 다른 출처로 보충)")]
    public void OpcodeSourceLinkOtherForms(string source, string expected) =>
        Assert.Equal(expected, HotfixPackage.OpcodeSourceLink(source));

    [Theory]
    [InlineData("deucalion main a7316e7f00 (2026-10-13) - korean 3", "[deucalion `a7316e7f00`](https://github.com/ff14wed/deucalion/commit/a7316e7f00)")]
    [InlineData("deucalion main xyz", "deucalion main xyz")]                   // 커밋 해시가 아니면 그대로
    [InlineData("직접 고친 값", "직접 고친 값")]
    [InlineData("deucalion release 1.5.1+x", "[deucalion 1.5.1+x](https://github.com/ff14wed/deucalion/releases/tag/1.5.1%2Bx)")]
    public void SignatureSourceLinkOtherForms(string comment, string expected) =>
        Assert.Equal(expected, HotfixPackage.SignatureSourceLink(comment));
}
