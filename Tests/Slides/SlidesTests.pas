namespace SlidesTests;

uses
  RemObjects.Elements.EUnit,
  RemObjects.Elements.Slides;

type
  Program = public static class
  public
    method Main(aArguments: array of String): Integer;
    begin
      var lResult := Runner.RunTests(Discovery.DiscoverTests) withListener(Runner.DefaultListener);
      exit if lResult.State = TestState.Succeeded then 0 else 1;
    end;
  end;

  DeckTests = public class(Test)
  private
    property TempRoot: not nullable String read Environment.TempFolder.FullPath;

    method MakeLink(aPath, aTarget: not nullable String; aDirectory: Boolean);
    begin
      {$IF TOFFEE}
      var lError: NSError := nil;
      Check.IsTrue(NSFileManager.defaultManager.createSymbolicLinkAtPath(aPath) withDestinationPath(aTarget) error(var lError));
      {$ELSE}
      if aDirectory then
        System.IO.Directory.CreateSymbolicLink(aPath, aTarget)
      else
        System.IO.File.CreateSymbolicLink(aPath, aTarget);
      {$ENDIF}
    end;
  public

    method ConvertsOnDemandAndKeepsTheMarkdownAndNarration;
    begin
      var lRoot := SlideFiles.CanonicalPath(Path.Combine(TempRoot, Guid.NewGuid.ToString));
      Folder.Create(lRoot);
      try
        var lPath := Path.Combine(lRoot, 'Talk.slides');
        SlideFiles.CreateNew(lPath, #$FEFF + '# Talk' + #13#10 + '![Logo](logo.svg)');
        var lBytes := SlideFiles.RevisionBytes(File.ReadBytes(lPath));
        var lOriginal := File.ReadText(lPath);
        var lLogo := Path.Combine(lRoot, 'logo.svg');
        SlideFiles.CreateNew(lLogo, '<svg/>');
        var lLegacy := Path.Combine(lRoot, 'Talk.slides-performance');
        Folder.Create(Path.Combine(lLegacy, 'audio'), true);
        SlideFiles.CreateNew(Path.Combine(lLegacy, 'performance.json'), '{"version":1}');
        SlideFiles.CreateNew(Path.Combine(lLegacy, 'audio', 'clip.pcm'), 'clip');
        Check.IsTrue(SlideFiles.DeckExists(lPath));
        Check.AreEqual(lPath, SlideFiles.DeckSource(lPath));
        Check.IsTrue(File.Exists(lPath));
        SlideFiles.EnsureDeckBundle(lPath);
        SlideFiles.EnsureDeckBundle(lPath);
        Check.AreEqual(Path.Combine(lPath, 'slides.md'), SlideFiles.DeckSource(lPath));
        Check.AreEqual(lBytes, SlideFiles.RevisionBytes(File.ReadBytes(SlideFiles.DeckSource(lPath))));
        Check.AreEqual('{"version":1}', File.ReadText(Path.Combine(lPath, 'performance', 'performance.json')));
        Check.AreEqual('clip', File.ReadText(Path.Combine(lPath, 'performance', 'audio', 'clip.pcm')));
        Check.AreEqual(lLogo, SlideFiles.Resolve(lRoot, SlideFiles.DeckFolder(lPath), 'logo.svg'));
        SlideFiles.CreateNew(Path.Combine(lPath, 'logo.svg'), '<svg>internal</svg>');
        Check.AreEqual(Path.Combine(lPath, 'logo.svg'), SlideFiles.Resolve(lRoot, SlideFiles.DeckFolder(lPath), 'logo.svg'));
        Check.IsFalse(SlideFiles.TryWriteSource(lPath, 'old revision', '# Updated'));
        Check.IsTrue(SlideFiles.TryWriteSource(lPath, lOriginal, '# Updated'));
        Check.AreEqual('# Updated', File.ReadText(SlideFiles.DeckSource(lPath)));
        Check.IsTrue(File.Exists(Path.Combine(lPath, 'performance', 'performance.json')));
        var lInvalid := Path.Combine(lRoot, 'Invalid.slides');
        Folder.Create(lInvalid);
        Check.IsFalse(SlideFiles.DeckExists(lInvalid));
        MakeLink(Path.Combine(lInvalid, 'slides.md'), lLogo, false);
        Check.IsFalse(SlideFiles.DeckExists(lInvalid));
      finally
        Folder.Delete(lRoot);
      end;
    end;

    method FailedConversionPreservesTheOriginalDocument;
    begin
      var lRoot := SlideFiles.CanonicalPath(Path.Combine(TempRoot, Guid.NewGuid.ToString));
      Folder.Create(lRoot);
      try
        var lPath := Path.Combine(lRoot, 'Talk.slides');
        SlideFiles.CreateNew(lPath, '# Original');
        MakeLink(Path.Combine(lRoot, 'Talk.slides-performance'), lRoot, true);
        var lFailed := false;
        try
          SlideFiles.EnsureDeckBundle(lPath);
        except
          on E: Exception do lFailed := true;
        end;
        Check.IsTrue(lFailed);
        Check.IsTrue(File.Exists(lPath));
        Check.AreEqual('# Original', File.ReadText(lPath));
        Check.AreEqual(1, Folder.GetSubfolders(lRoot).Count);
      finally
        Folder.Delete(lRoot);
      end;
    end;

    {$IF ECHOES}
    method RecoversPackageAfterOriginalMovedBeforePublish;
    begin
      var lRoot := SlideFiles.CanonicalPath(Path.Combine(TempRoot, Guid.NewGuid.ToString));
      Folder.Create(lRoot);
      try
        var lPath := Path.Combine(lRoot, 'Talk.slides');
        SlideFiles.CreateNew(lPath, '# Original' + #13#10);
        var lKey := if System.OperatingSystem.IsWindows then lPath.ToUpperInvariant else lPath;
        var lPending := Path.Combine(lRoot, '.slides-converting-' + SlideFiles.Revision(lKey));
        var lPackage := Path.Combine(lPending, 'package');
        Folder.Create(Path.Combine(lPackage, 'performance'), true);
        SlideFiles.CreateNew(Path.Combine(lPending, 'document'), lPath);
        SlideFiles.CreateNew(Path.Combine(lPackage, 'performance', 'performance.json'), '{}');
        System.IO.File.Move(lPath, Path.Combine(lPackage, 'slides.md'));
        Check.IsTrue(SlideFiles.DeckExists(lPath));
        Check.AreEqual('# Original' + #13#10, File.ReadText(SlideFiles.DeckSource(lPath)));
        Check.AreEqual('{}', File.ReadText(Path.Combine(lPath, 'performance', 'performance.json')));
        Check.IsFalse(Folder.Exists(lPending));
      finally
        Folder.Delete(lRoot);
      end;
    end;
    {$ENDIF}

    method MapsSourceLinesUsingParsedSlideBoundaries;
    begin
      var lDeck := new SlideDeck(["---", "title: Example", "---", "# First", "",
        "```text", "---", "```", "<!--", "---", "-->", "---", "layout: section", "---", "# Second"].JoinedString(#13#10) as not nullable);
      Check.AreEqual(1, lDeck.SlideNumberForSourceLine(0));
      Check.AreEqual(1, lDeck.SlideNumberForSourceLine(6));
      Check.AreEqual(1, lDeck.SlideNumberForSourceLine(9));
      Check.AreEqual(2, lDeck.SlideNumberForSourceLine(11));
      Check.AreEqual(2, lDeck.SlideNumberForSourceLine(14));
      Check.AreEqual(0, new SlideDeck("").SlideNumberForSourceLine(0));
    end;

    method HiddenPagesKeepSourceIndicesAndSkipPresentation;
    begin
      var lDeck := new SlideDeck(["---", "hide: true", "---", "# Hidden cover", "---",
        "# Visible", "---", "hide: true", "---", "# Hidden middle", "---", "# Last",
        "", "<small>Notice</small>"].JoinedString(#10) as not nullable);
      Check.AreEqual(4, lDeck.Count);
      Check.AreEqual(4, lDeck.Outline.Count);
      Check.AreEqual(3, lDeck.AuthoredSlideForSourceLine(9));
      Check.AreEqual(4, lDeck.AuthoredSlideForSourceLine(11));
      Check.AreEqual("true", lDeck.ReadSlide(3)["frontMatter"]["hide"].StringValue);
      Check.AreEqual(1, lDeck.SlideNumberForSourceLine(0));
      Check.AreEqual(1, lDeck.SlideNumberForSourceLine(9));
      Check.AreEqual(2, lDeck.SlideNumberForSourceLine(11));
      var lSlides := new SlideDeck(lDeck.Serialize).Render(TempRoot, TempRoot, false)["slides"] as JsonArray;
      Check.AreEqual(2, lSlides.Count);
      Check.IsTrue(lSlides[0]["html"].StringValue.Contains("Visible"));
      Check.IsTrue(lSlides[1]["html"].StringValue.Contains("<small>Notice</small>"));
      Check.AreEqual(0, new SlideDeck("---"+#10+"hide: true"+#10+"---"+#10+"# Hidden").SlideNumberForSourceLine(3));
    end;

    method ReadsMarkdownAndTrailingSpeakerNotesSeparately;
    begin
      var lDeck := new SlideDeck(["# First", "", "<!--", "Keep this detail for the speaker.", "-->", "  ", "---", "# Next"].JoinedString(#13#10) as not nullable);
      var lFirst := lDeck.ReadSlide(1);
      Check.AreEqual("# First", lFirst["markdown"].StringValue);
      Check.AreEqual("Keep this detail for the speaker.", lFirst["notes"].StringValue);
      Check.AreEqual("", lDeck.ReadSlide(2)["notes"].StringValue);
    end;

    method RendersSignedHorizontalRowsInPrecomputedOrder;
    begin
      var lDeck := new SlideDeck(['# Growth', '', '<BarChart signed unit="%" :rows="[',
        '{label: ''Pascal'', value: 51, category: ''pascal'', note: ''before & after''},',
        '{label: ''Ada'', value: -29, category: ''older''}]" />'].JoinedString(#10) as not nullable);
      var lHtml := lDeck.Render(TempRoot, TempRoot, false)["slides"][0]["html"].StringValue;
      Check.IsTrue(lHtml.Contains('class="bar-chart horizontal-bars"'));
      Check.IsTrue(lHtml.Contains('class="growth-row chart-pascal" title="before &amp; after"'));
      Check.IsTrue(lHtml.Contains('>+51%</span>'));
      Check.IsTrue(lHtml.Contains('style="width:0%"'));
    end;

    method RendersRatioGuidesWithPrecomputedBars;
    begin
      var lDeck := new SlideDeck(['# Growth', '',
        '<BarChart :reference="1" reference-label="1 = kept pace" :decimals="2" :band="{from:0.27,to:0.32,label:''A & B''}" :rows="[{label:''Pascal'',value:0.45}]" />'].JoinedString(#10) as not nullable);
      var lHtml := lDeck.Render(TempRoot, TempRoot, false)["slides"][0]["html"].StringValue;
      Check.IsTrue(lHtml.Contains('class="growth-reference" style="left:92.'));
      Check.IsTrue(lHtml.Contains('class="growth-band"'));
      Check.IsTrue(lHtml.Contains('A &amp; B'));
      Check.IsTrue(lHtml.Contains('>0.45</span>'));
    end;

    method RendersLiteralChartDataAndLeavesBindingsAndCodeAlone;
    begin
      var lDeck := new SlideDeck(['# Rankings', '',
        '<ChartLegend width="auto" :items="[{label: ''Pascal'', color: ''accent''}]" />', '',
        '<BarChart vertical unit="%" :decimals="2" :rows="[',
        '  {label: ''A & B'', value: 0.78, category: ''mainstream''},',
        ']" />', '', '<BarChart vertical :rows="rows" />', '',
        '```text', '<BarChart vertical :rows="[]" />', '```'].JoinedString(#10) as not nullable);
      var lHtml := lDeck.Render(TempRoot, TempRoot, false)["slides"][0]["html"].StringValue;
      Check.IsTrue(lHtml.Contains('class="chart-legend chart-auto"'));
      Check.IsTrue(lHtml.Contains('class="chart-column chart-mainstream" title="A &amp; B: 0.78%"'));
      Check.IsTrue(lHtml.Contains('&lt;BarChart'));
      Check.IsTrue(lHtml.Contains('<code class='));
    end;

    method SwitchRendersNumberedCasesAndTimedColumns;
    begin
      var lDeck := new SlideDeck(['# Sequence', '', '<v-switch>', '<template #0>', '', 'Opening', '',
        '</template>', '<template #1-4>', '', 'Later', '', '</template>', '</v-switch>', '',
        '<div class="reflection" v-click="2">', '', 'Side note', '', '</div>', '',
        '<v-click at="3">', '', 'Closing', '', '</v-click>'].JoinedString(#10) as not nullable);
      var lHtml := lDeck.Render(TempRoot, TempRoot, false)["slides"][0]["html"].StringValue;
      Check.IsTrue(lHtml.Contains('class="slide-switch"'));
      Check.IsTrue(lHtml.Contains('data-switch-start="0" data-switch-end="1"'));
      Check.IsTrue(lHtml.Contains('data-switch-start="1" data-switch-end="4"'));
      Check.IsTrue(lHtml.Contains('<div class="reflection" v-click="2">'));
      Check.IsTrue(lHtml.Contains('data-click-at="3"'));
      Check.IsFalse(lHtml.Contains('&lt;template'));
    end;

    method PullQuoteRendersNamedSlotsAndExplicitRevealBounds;
    begin
      var lDeck := new SlideDeck(['---', 'theme: ekon', '---', '<PullQuote>', '',
        '*Quotation*', '', '<template #source>Author</template>', '<template #after>',
        '<div v-click="[1, 2]">', '', 'Question', '', '</div>', '</template>', '</PullQuote>'].JoinedString(#10) as not nullable);
      var lSlide := lDeck.Render(TempRoot, TempRoot, false)["slides"][0];
      Check.IsTrue(lSlide["ekon"].BooleanValue);
      var lHtml := lSlide["html"].StringValue;
      Check.IsTrue(lHtml.Contains('class="pull-quote"'));
      Check.IsTrue(lHtml.Contains('class="quote-source"'));
      Check.IsTrue(lHtml.Contains('class="quote-after"'));
      Check.IsTrue(lHtml.Contains('data-quote-start="1" data-quote-end="2"'));
      Check.IsFalse(lHtml.Contains('&lt;template'));
    end;

    method RendersNotesRevealsAndDurations;
    begin
      var lDeck := new SlideDeck("---"+#10+"title: Example"+#10+"duration: 5m"+#10+"slideDuration: 1:30"+#10+
        "---"+#10+"# First"+#10#10+"<v-clicks>"+#10#10+"- One"+#10#10+"</v-clicks>"+#10#10+
        "```text"+#10+"---"+#10+"```"+#10#10+"<!--"+#10+"Only for the speaker"+#10+"-->"+#10+
        "---"+#10+"# Second");
      Check.AreEqual(2, lDeck.Count);
      var lPresenter := lDeck.Render(TempRoot, TempRoot, true);
      var lSlides := lPresenter["slides"] as JsonArray;
      var lFirst := lSlides[0] as JsonObject;
      Check.IsTrue(lFirst["html"].StringValue.Contains('data-reveal="list"'));
      Check.IsTrue(lFirst["html"].StringValue.Contains("<code class="));
      Check.IsTrue(lFirst["notes"].StringValue.Contains("Only for the speaker"));
      Check.AreEqual(Int64(90), lFirst["duration"].IntegerValue);
      Check.AreEqual(Int64(300), lPresenter["duration"].IntegerValue);
      var lAudience := lDeck.Render(TempRoot, TempRoot, false);
      Check.IsFalse(assigned(((lAudience["slides"] as JsonArray)[0] as JsonObject)["notes"]));
    end;

    method RendersInlineStylingWhileEscapingOtherHtml;
    begin
      var lDeck := new SlideDeck('<span class="eyebrow">01 · AI consulting</span>' + #10#10 +
        '# AI that works<span class="headline-punctuation">.</span>' + #10#10 +
        'First<br/>second <span class=''two classes''>text</span>' + #10#10 +
        '<span class="eyebrow" onclick="example()">escaped</span> <script>escaped</script>' + #10#10 +
        '`<span class="example">literal</span>`');
      var lSlide := (lDeck.Render(TempRoot, TempRoot, false)["slides"] as JsonArray)[0] as JsonObject;
      var lHtml := lSlide["html"].StringValue;
      Check.IsTrue(lHtml.Contains('<p><span class="eyebrow">01 · AI consulting</span></p>'));
      Check.IsTrue(lHtml.Contains('AI that works<span class="headline-punctuation">.</span></h1>'));
      Check.IsTrue(lHtml.Contains("First<br/>second"));
      Check.IsTrue(lHtml.Contains('<span class=''two classes''>text</span>'));
      Check.IsFalse(lHtml.Contains('<span class="eyebrow" onclick='));
      Check.IsFalse(lHtml.Contains('<script>'));
      Check.IsTrue(lHtml.Contains('<code>&lt;span'));
    end;

    method RendersClassedDivBlocksWithMarkdownContent;
    begin
      var lSource := '<div class="byline">Author<br>**Affiliation**</div>' + #10#10 +
        '<div class="wrapper">' + #10 + '* A list item' + #10 + '</div>' + #10#10 +
        '<div class="byline" onclick="example()">Escaped</div>' + #10#10 +
        '<div><script>escaped</script></div>' + #10#10 +
        '~~~html' + #10 + '<div class="byline">Literal</div>' + #10 + '~~~';
      var lSlide := (new SlideDeck(lSource).Render(TempRoot, TempRoot, false)["slides"] as JsonArray)[0] as JsonObject;
      var lHtml := lSlide["html"].StringValue;
      Check.IsTrue(lHtml.Contains('<div class="byline">Author<br><strong>Affiliation</strong></div>'));
      Check.IsTrue(lHtml.Contains('<div class="wrapper">'));
      Check.IsTrue(lHtml.Contains('<li>A list item</li>'));
      Check.IsFalse(lHtml.Contains('<div class="byline" onclick='));
      Check.IsFalse(lHtml.Contains('<script>'));
      Check.IsTrue(lHtml.Contains('&lt;div class="byline"&gt;Literal&lt;/div&gt;'));
    end;

    method RendersNamedSlotsInSourceOrderAndPreservesFencedMarkers;
    begin
      var lSource := "---" + #10 + "layout: two-cols-header" + #10 + "---" + #10 + "# Header" + #10 +
        "::right::" + #10 + "<v-click>" + #10 + "Right" + #10 + "</v-click>" + #10 +
        "::left::" + #10 + '<v-click>' + #10 + "Left" + #10 + "</v-click>" + #10 + '~~~text' + #10 +
        '::bottom::' + #10 + '<<< missing.pas' + #10 + '~~~' + #10 +
        "::bottom::" + #10 + "Footer" + #10 + "<!--" + #10 + "::notes::" + #10 + "-->";
      var lSlide := (new SlideDeck(lSource).Render(TempRoot, TempRoot, true)["slides"] as JsonArray)[0] as JsonObject;
      var lHtml := lSlide["html"].StringValue;
      Check.IsTrue(lHtml.Contains('class="slide-slot-grid"'));
      Check.IsTrue(lHtml.IndexOf('data-slot="right"') < lHtml.IndexOf('data-slot="left"'));
      Check.IsTrue(lHtml.Contains('data-slot="bottom"'));
      Check.IsTrue(lHtml.Contains('::bottom::' + #10 + '&lt;&lt;&lt; missing.pas'));
      Check.IsTrue(lSlide["notes"].StringValue.Contains("::notes::"));
      Check.IsFalse(assigned(lSlide["diagnostics"]));
      var lFallback := (new SlideDeck(lSource.Replace("two-cols-header", "unknown")).Render(TempRoot, TempRoot, true)["slides"] as JsonArray)[0] as JsonObject;
      Check.IsFalse(lFallback["html"].StringValue.Contains('class="slide-slot-grid"'));
      Check.IsTrue(assigned(lFallback["diagnostics"]));
    end;

    method RendersStaticCodeRunLayoutAndCallouts;
    begin
      var lSource := '---' + #10 + 'layout: code-run' + #10 + '---' + #10 + '# Demo' + #10 +
        '::bottomleft::' + #10 + '<Aside v-click="''+2''" title="Details <here>">' + #10 +
        '* Read **this**' + #10 + '</Aside>' + #10 + '::output::' + #10 +
        '<RunPanel id="demo" title="demo.py" fill />';
      var lSlide := (new SlideDeck(lSource).Render(TempRoot, TempRoot, true)["slides"] as JsonArray)[0] as JsonObject;
      var lHtml := lSlide["html"].StringValue;
      Check.IsTrue(lHtml.Contains('data-slot="bottomleft"'));
      Check.IsTrue(lHtml.Contains('data-reveal="click" data-reveal-delay="2"'));
      Check.IsTrue(lHtml.Contains('Details &lt;here&gt;'));
      Check.IsTrue(lHtml.Contains('<strong>this</strong>'));
      Check.IsTrue(lHtml.Contains('data-slot="output"'));
      Check.IsTrue(lHtml.Contains('Live output unavailable.'));
      Check.IsFalse(assigned(lSlide["diagnostics"]));
    end;

    method TracksAndConfinesExternalCodeIncludes;
    begin
      var lRoot := SlideFiles.CanonicalPath(Path.Combine(TempRoot, Guid.NewGuid.ToString));
      var lDeckFolder := Path.Combine(lRoot, "decks");
      Folder.Create(lRoot, true);
      Folder.Create(lDeckFolder, true);
      try
        var lPath := Path.Combine(lRoot, "Example.pas");
        SlideFiles.CreateNew(lPath, 'writeLn("<example>");' + #10 + '---');
        SlideFiles.CreateNew(Path.Combine(lDeckFolder, "Second file.py"), "print(123)");
        var lPackage := Path.Combine(lRoot, "Demo.slides-theme");
        Folder.Create(lPackage, true);
        SlideFiles.CreateNew(Path.Combine(lPackage, "theme.json"), '{"version":1,"layouts":{"code-compare":["left","right","output"]}}');
        var lSource := "---" + #10 + "style: ../Demo.slides-theme" + #10 + "layout: code-compare" + #10 + "---" + #10 +
          "# Demo" + #10 + "::left::" + #10 + "<<< @/Example.pas {1|2}" + #10 +
          "::right::" + #10 + '<<< "@/Second file.py" python {monaco} {height:''330px''}' + #10 + "::output::" + #10 + "Output";
        var lDeck := new SlideDeck(lSource);
        var lFirst := lDeck.Render(lRoot, lDeckFolder, true);
        var lSlide := (lFirst["slides"] as JsonArray)[0] as JsonObject;
        var lHtml := lSlide["html"].StringValue;
        Check.IsTrue(lHtml.Contains('class="slide-slot-grid"'));
        Check.IsTrue(lHtml.Contains('class="language-pascal {1|2}"'));
        Check.IsTrue(lHtml.Contains('&lt;example&gt;'));
        Check.IsTrue(lHtml.Contains('class="language-python">print(123)'));
        Check.IsTrue((lSlide["diagnostics"] as JsonArray)[0].StringValue.Contains("Unsupported editor options"));
        var lOutside := new SlideDeck("# Outside" + #10 + "<<< ../Example.pas");
        Check.IsTrue(((lOutside.Render(lDeckFolder, lDeckFolder, true)["slides"] as JsonArray)[0] as JsonObject)["includeError"].BooleanValue);
        SlideFiles.WriteAtomically(lPath, "updated snippet");
        var lSecond := lDeck.Render(lRoot, lDeckFolder, false);
        Check.IsTrue(lFirst["revision"].StringValue <> lSecond["revision"].StringValue);
        Check.IsFalse(assigned(((lSecond["slides"] as JsonArray)[0] as JsonObject)["diagnostics"]));
        File.Delete(lPath);
        var lMissing := lDeck.Render(lRoot, lDeckFolder, false);
        Check.IsTrue(lSecond["revision"].StringValue <> lMissing["revision"].StringValue);
        Check.IsTrue(((lMissing["slides"] as JsonArray)[0] as JsonObject)["includeError"].BooleanValue);
      finally
        Folder.Delete(lRoot);
      end;
    end;

    method ConfiguresTimersIndependently;
    begin
      for each lSetting in ["presentationTimer", "slideTimer"] do begin
        var lDeck := new SlideDeck("---" + #10 + lSetting + ": false" + #10 + "---" + #10 + "# Slide");
        var lPresenter := lDeck.Render(TempRoot, TempRoot, true);
        Check.IsTrue(assigned(lPresenter[lSetting]));
        Check.IsFalse(lPresenter[lSetting].BooleanValue);
        var lOtherSetting := if lSetting = "presentationTimer" then "slideTimer" else "presentationTimer";
        Check.IsFalse(assigned(lPresenter[lOtherSetting]));
        Check.IsFalse(assigned(lDeck.Render(TempRoot, TempRoot, false)[lSetting]));
      end;
    end;

    method AppliesARevisionChangingBatch;
    begin
      var lDeck := new SlideDeck("# One"+#10+"---"+#10+"# Two");
      var lEdits := JsonArray.TryFromString('[{"op":"insert","slide":3,"markdown":"# Three","frontMatter":{"layout":"cover"}},'+
        '{"op":"move","slide":3,"to":1},{"op":"update","slide":1,"notes":"Timing cue"},{"op":"delete","slide":2}]');
      var lDraft := new SlideDeck(lDeck.Apply(lEdits));
      Check.AreEqual(2, lDraft.Count);
      Check.IsTrue(lDraft.Revision <> lDeck.Revision);
      Check.AreEqual("Three", (lDraft.Outline[0] as JsonObject)["title"].StringValue);
      var lFirst := (lDraft.Render(TempRoot, TempRoot, true)["slides"] as JsonArray)[0] as JsonObject;
      Check.AreEqual("cover", lFirst["layout"].StringValue);
      Check.IsTrue(lFirst["notes"].StringValue.Contains("Timing cue"));
      var lCleared := new SlideDeck(lDraft.Apply(JsonArray.TryFromString(
        '[{"op":"update","slide":1,"frontMatter":{"layout":null}}]')));
      var lClearedFirst := (lCleared.Render(TempRoot, TempRoot, false)["slides"] as JsonArray)[0] as JsonObject;
      Check.AreEqual("default", lClearedFirst["layout"].StringValue);
    end;

    method RejectsMalformedEditsAndStyles;
    begin
      var lDeck := new SlideDeck("# First" + #10#10 + "<!-- private -->");
      var lEdited := new SlideDeck(lDeck.Apply(JsonArray.TryFromString(
        '[{"op":"update","slide":1,"markdown":"# Revised"}]')));
      Check.IsTrue(((lEdited.Render(TempRoot, TempRoot, true)["slides"] as JsonArray)[0] as JsonObject)["notes"].StringValue.Contains("private"));
      try
        lDeck.Apply(JsonArray.TryFromString('[{"op":"delete","slide":1},{"op":"move","slide":2,"to":1}]'));
        Check.IsTrue(false);
      except
        on E: Exception do Check.AreEqual(1, lDeck.Count);
      end;
      try
        SlideDeck.ParseStyle('{"version":1,"light":{"backgroundColor":"invalid"}}');
        Check.IsTrue(false);
      except
        on E: Exception do Check.IsTrue((E.Message as String).Contains("color"));
      end;
    end;

    method ResolvesAliasesForNewFiles;
    begin
      var lRoot := SlideFiles.CanonicalPath(Path.Combine(TempRoot, Guid.NewGuid.ToString));
      Folder.Create(lRoot);
      try
        var lFolder := Path.Combine(lRoot, 'real');
        Folder.Create(lFolder);
        var lAlias := Path.Combine(lRoot, 'alias');
        MakeLink(lAlias, lFolder, true);
        var lCanonical := SlideFiles.CanonicalPath(Path.Combine(lFolder, 'new.slides'));
        Check.AreEqual(lCanonical, SlideFiles.CanonicalPath(Path.Combine(lAlias, 'new.slides')));
        Check.IsTrue(SlideFiles.IsWithin(lFolder, lCanonical));
      finally
        Folder.Delete(lRoot);
      end;
    end;

    method SplitLanguageOrderIsIndependentOfCaptionSetup;
    begin
      var lSource := "---" + #10 + "language: en" + #10 + "translations: pap, nl" + #10 +
        "split: en, de, nl, pap" + #10 + "translation: es" + #10 + "---" + #10 + "# Slide";
      var lDeck := new SlideDeck(SlideDeck.SetCaptionSettings(lSource, true, false, "de + pap"));
      Check.AreEqual("en,de,nl,pap", lDeck.SplitLanguages.JoinedString(","));
      Check.AreEqual("de + pap", lDeck.TranslationLanguage);
      Check.AreEqual("pap, nl", lDeck.TranslationLanguages);
    end;

    method BasicGridRequiresTwoToFourDistinctConfiguredLanguages;
    begin
      for each lSplit in ["", "en", "en, EN", "en,de,nl,fr,es"] do begin
        var lDeck := new SlideDeck("---" + #10 + "split: " + lSplit + #10 + "---" + #10 + "# One");
        Check.AreEqual(0, lDeck.AudienceGridLanguages.Count);
      end;
      var lDeck := new SlideDeck("---" + #10 + "split: DE, en, de, nl" + #10 + "---" + #10 + "# One");
      Check.AreEqual("de,en,nl", lDeck.AudienceGridLanguages.JoinedString(","));
    end;

    method HostsIndependentPreviewsAndRestarts;
    begin
      var lRoot := SlideFiles.CanonicalPath(Path.Combine(TempRoot, Guid.NewGuid.ToString));
      Folder.Create(lRoot, true);
      var lHost := new SlideHost(lRoot, lRoot);
      try
        var lOne := Path.Combine(lRoot, "one.slides");
        var lTwo := Path.Combine(lRoot, "two.slides");
        SlideFiles.CreateNew(lOne, "---" + #10 + "language: en" + #10 + "split: en, de, es, nl" + #10 + "---" + #10 + "# One");
        SlideFiles.CreateNew(Path.Combine(lRoot, "one-de.slides"), "---" + #10 + "language: fr" + #10 + "---" + #10 + "# Un");
        SlideFiles.CreateNew(Path.Combine(lRoot, "one-nl.slides"), "# Een");
        SlideFiles.CreateNew(lTwo, "# Two");
        var lFirst := lHost.OpenDeck(lRoot, lOne);
        var lCompanion := Path.Combine(lRoot, "one-de.slides");
        SlideFiles.EnsureDeckBundle(lCompanion);
        SlideFiles.CreateNew(Path.Combine(lCompanion, "art.svg"), "<svg/>");
        SlideFiles.WriteAtomically(SlideFiles.DeckSource(lCompanion),
          "---" + #10 + "language: fr" + #10 + "---" + #10 + "# Un" + #10 + "![Illustration](art.svg)");
        SlideFiles.EnsureDeckBundle(lOne);
        var lGerman := JsonObject.FromString(Http.GetString(Url.UrlWithString(lFirst.URL + "deck?pane=1&language=de")));
        Check.AreEqual("de", lGerman["language"]:StringValue);
        Check.IsTrue(lGerman["slides"][0]["html"].StringValue.Contains("one%2Dde%2Eslides%2Fart%2Esvg"));
        Check.AreEqual("fr", lGerman["captionLanguage"]:StringValue);
        Check.AreEqual("en,fr", lHost.SplitCaptionLanguages(lFirst, new SlideDeck(File.ReadText(SlideFiles.DeckSource(lOne)))).JoinedString(","));
        var lDutch := JsonObject.FromString(Http.GetString(Url.UrlWithString(lFirst.URL + "deck?pane=1&language=nl")));
        Check.IsFalse(length(lDutch["captionLanguage"]:StringValue) > 0);
        var lSpanish := JsonObject.FromString(Http.GetString(Url.UrlWithString(lFirst.URL + "deck?pane=1&language=es")));
        Check.AreEqual("original", lSpanish["language"]:StringValue);
        Check.IsFalse(length(lSpanish["captionLanguage"]:StringValue) > 0);
        var lPresenterURL := Url.UrlWithString(lFirst.URL + "deck?presenter=1");
        var lPresenter := JsonObject.FromString(Http.GetString(lPresenterURL));
        Check.AreEqual(3, lPresenter["gridLanguages"].Count);
        Check.AreEqual("en", lPresenter["gridLanguages"][0].StringValue);
        Check.AreEqual("de", lPresenter["gridLanguages"][1].StringValue);
        Check.AreEqual("nl", lPresenter["gridLanguages"][2].StringValue);
        Check.IsFalse(lPresenter["hasCaptionControls"].BooleanValue);
        lHost.OpenCaptionControls := (root, path) -> begin end;
        var lEnabled := JsonObject.FromString(Http.GetString(lPresenterURL));
        Check.IsTrue(lEnabled["hasCaptionControls"].BooleanValue);
        Check.IsTrue(lEnabled["revision"].StringValue <> lPresenter["revision"].StringValue);
        SlideFiles.CreateNew(Path.Combine(lRoot, "one-es.slides"), "# Uno");
        Check.AreEqual(4, JsonObject.FromString(Http.GetString(lPresenterURL))["gridLanguages"].Count);
        File.Delete(Path.Combine(lRoot, "one-es.slides"));
        Check.AreEqual(3, JsonObject.FromString(Http.GetString(lPresenterURL))["gridLanguages"].Count);
        lHost.DiscoverAudienceEditions := true;
        SlideFiles.CreateNew(Path.Combine(lRoot, "one-it.slides"), "# Uno");
        SlideFiles.CreateNew(Path.Combine(lRoot, "one-ja.slides"), "# One" + #10#10 + "---" + #10#10 + "# Two");
        var lBasic := JsonObject.FromString(Http.GetString(lPresenterURL));
        Check.AreEqual("de,it,nl", (lBasic["languages"] as JsonArray).Select(t -> t.StringValue).JoinedString(","));
        Check.AreEqual("it", JsonObject.FromString(Http.GetString(Url.UrlWithString(lFirst.URL + "deck?language=it")))["language"].StringValue);
        var lPort := lHost.Port;
        var lSecond := lHost.OpenDeck(lRoot, lTwo);
        Check.IsTrue(lPort > 0);
        Check.AreEqual(lPort, lHost.Port);
        Check.IsTrue(lFirst.URL <> lSecond.URL);
        // Captions belong to one audience and must never advance its presentation.
        lFirst.SetSplitLanguages(new List<String>("en", "de"));
        lFirst.SetSplitCaption("Guten Morgen", "de");
        lFirst.SetAudienceCaption("Bon dia", "pap");
        var lState := JsonObject.FromString(Http.GetString(Url.UrlWithString(lFirst.URL + "state")));
        Check.AreEqual("Guten Morgen", lState["splitCaptions"]["de"]:StringValue);
        Check.AreEqual(2, lState["split"].Count);
        Check.AreEqual("Bon dia", lState["caption"]:StringValue);
        Check.AreEqual("pap", lState["captionLanguage"]:StringValue);
        Check.IsFalse(assigned(lState["positionVersion"]));
        var lOther := JsonObject.FromString(Http.GetString(Url.UrlWithString(lSecond.URL + "state")));
        Check.IsFalse(assigned(lOther["caption"]));
        lFirst.SetAudienceCaption("", nil);
        var lCleared := JsonObject.FromString(Http.GetString(Url.UrlWithString(lFirst.URL + "state")));
        Check.AreEqual("", lCleared["caption"]:StringValue);
        Check.AreEqual(2, lHost.ListPreviews(lRoot).Count);
        Check.IsTrue(lHost.CloseDeck(lRoot, lOne));
        Check.AreEqual(1, lHost.ListPreviews(lRoot).Count);
        lHost.Stop;
        Check.AreEqual(0, lHost.Port);
        Check.AreEqual(0, lHost.ListPreviews(lRoot).Count);
        Check.IsTrue(lHost.OpenDeck(lRoot, lTwo).URL <> lSecond.URL);
        Check.IsTrue(lHost.Port > 0);
      finally
        lHost.Stop;
        Folder.Delete(lRoot);
      end;
    end;

    method ExportsLocalAssetsWithoutStartingTheHost;
    begin
      var lRoot := SlideFiles.CanonicalPath(Path.Combine(TempRoot, Guid.NewGuid.ToString));
      Folder.Create(lRoot, true);
      try
        SlideFiles.CreateNew(Path.Combine(lRoot, "presenter.html"),
          '<html><head><link rel="stylesheet" href="slides.css"></head><body><script type="module" src="slides.js"></script></body></html>');
        SlideFiles.CreateNew(Path.Combine(lRoot, "slides.css"), 'body { background: url("assets/background-light.png") }');
        SlideFiles.CreateNew(Path.Combine(lRoot, "slides.js"), 'document.title = "Audience";');
        SlideFiles.CreateNew(Path.Combine(lRoot, "highlight.pack.js"), '');
        SlideFiles.CreateNew(Path.Combine(lRoot, "highlight-vs.css"), "");
        SlideFiles.CreateNew(Path.Combine(lRoot, "background-light.png"), 'test light background');
        SlideFiles.CreateNew(Path.Combine(lRoot, "background-dark.png"), 'test dark background');
        SlideFiles.CreateNew(Path.Combine(lRoot, "shared art.svg"), '<svg xmlns="http://www.w3.org/2000/svg"></svg>');
        SlideFiles.CreateNew(Path.Combine(lRoot, "demo.pas"), "embedded snippet content");
        var lPath := Path.Combine(lRoot, "test.slides");
        SlideFiles.CreateNew(lPath, "---" + #10 + "logo: shared art.svg" + #10 + "---" + #10 +
          "# Audience" + #10#10 + "![Shared art](<shared art.svg>)" + #10#10 + "<<< ./demo.pas" + #10#10 + "<!-- Private note -->");
        var lHost := new SlideHost(lRoot, lRoot);
        var lHtml := lHost.ExportAudienceHtml(lRoot, lPath);
        SlideFiles.EnsureDeckBundle(lPath);
        Check.IsTrue(lHost.ExportAudienceHtml(lRoot, lPath).Contains("embedded snippet content"));
        Check.AreEqual(0, lHost.Port);
        Check.IsTrue(lHtml.Contains('id="exported-deck"'));
        Check.IsFalse(lHtml.Contains('data:image/'));
        Check.IsTrue(lHtml.Contains('shared%20art.svg'));
        Check.IsTrue(lHtml.Contains("embedded snippet content"));
        Check.IsFalse(lHtml.Contains("Private note"));
        Check.IsFalse(lHtml.Contains('src="slides.js"'));
        var lOutput := Path.Combine(lRoot, 'audience.html');
        lHost.WriteAudienceHtml(lRoot, lPath, lOutput);
        var lExport := File.ReadText(lOutput);
        Check.IsTrue(lExport.Contains('slide-assets-'));
        Check.IsFalse(lExport.Contains('data:image/'));
        var lPreviewFolder := Path.Combine(lRoot, 'preview');
        Folder.Create(lPreviewFolder);
        File.WriteText(SlideFiles.DeckSource(lPath), "# Other slide" + #10#10 + "![unused](other.svg)" + #10#10 + "---" + #10#10 + "# Selected slide");
        SlideFiles.CreateNew(Path.Combine(lRoot, "other.svg"), "<svg/>");
        var lPreview := lHost.PreviewAudienceHtml(lRoot, lPath, 2, lPreviewFolder);
        Check.IsTrue(lPreview.Contains("Selected slide"));
        Check.IsFalse(lPreview.Contains("Other slide"));
        Check.IsFalse(Folder.GetFiles(lPreviewFolder).Any(f -> f.EndsWith(".svg")));
      finally
        Folder.Delete(lRoot);
      end;
    end;

    method CaptionSettingsRoundTripWithoutChangingDeckLanguageOrSlides;
    begin
      var lSource := #$FEFF + "---" + #13#10 + "language: en" + #13#10 + "translations: pap, nl" + #13#10 +
        "# keep comment" + #13#10 + "---" + #13#10 + "# One" + #13#10 + "translation: body text";
      var lText := SlideDeck.SetCaptionSettings(lSource, true, true, "nl + pap");
      var lDeck := new SlideDeck(lText);
      Check.IsTrue(lText.Contains("translation: nl + pap" + #13#10));
      Check.IsTrue(lText.EndsWith(lSource.Substring(6)));
      Check.AreEqual("en", lDeck.Language);
      Check.AreEqual("pap, nl", lDeck.TranslationLanguages);
      Check.AreEqual("nl + pap", lDeck.TranslationLanguage);
      Check.IsTrue(lDeck.DubbingEnabled and lDeck.CaptionsEnabled);
      lText := SlideDeck.SetCaptionSettings(lText, false, true, "es");
      lDeck := new SlideDeck(lText);
      Check.IsFalse(lText.Contains("nl + pap"));
      Check.IsFalse(lDeck.DubbingEnabled);
      Check.IsTrue(lDeck.CaptionsEnabled);
      Check.AreEqual("es", lDeck.TranslationLanguage);
      Check.AreEqual("de", new SlideDeck(SlideDeck.SetCaptionSettings("# Bare deck", true, false, "de")).TranslationLanguage);
    end;

    method RendersSharedThemeAndTracksStylesheetAndArtworkChanges;
    begin
      var lRoot := SlideFiles.CanonicalPath(Path.Combine(TempRoot, Guid.NewGuid.ToString));
      var lPackage := Path.Combine(lRoot, "Studio.slides-theme");
      var lFolder := Path.Combine(lRoot, "decks");
      Folder.Create(lPackage, true);
      Folder.Create(lFolder, true);
      try
        var lArt := Path.Combine(lPackage, "logo.svg");
        var lCss := Path.Combine(lPackage, "theme.css");
        SlideFiles.CreateNew(lArt, '<svg xmlns="http://www.w3.org/2000/svg"/>');
        SlideFiles.CreateNew(lCss, '/* Theme comment */ .callout { background-image: url("logo.svg"); }');
        SlideFiles.CreateNew(Path.Combine(lPackage, "theme.json"),
          '{"version":1,"stylesheet":"theme.css","light":{"logo":"logo.svg","background":"logo.svg"}}');
        var lReference := "../Studio.slides-theme";
        var lSource := "---" + #13#10 + "# preserve" + #13#10 + "title: Example" + #13#10 + "---" + #13#10 +
          "# One" + #13#10 + "---" + #13#10 + "background: false" + #13#10 + "---" + #13#10 + "# Two";
        var lUpdated := SlideDeck.SetStyleReference(lSource, lReference);
        Check.IsTrue(lUpdated.Contains("# preserve" + #13#10 + "title: Example"));
        var lDeck := new SlideDeck(lUpdated);
        Check.AreEqual(lReference, lDeck.StyleReference);
        var lFirst := lDeck.Render(lRoot, lFolder, true);
        Check.IsFalse(assigned(lFirst["styleError"]));
        Check.IsTrue(lFirst["themeCss"].StringValue.Contains('url("deck?file='));
        Check.AreEqual("false", ((lFirst["slides"] as JsonArray)[1] as JsonObject)["background"].StringValue);
        SlideFiles.WriteAtomically(lArt, '<svg xmlns="http://www.w3.org/2000/svg"><rect/></svg>');
        var lSecond := lDeck.Render(lRoot, lFolder, true);
        Check.IsTrue(lFirst["revision"].StringValue <> lSecond["revision"].StringValue);
        Check.IsTrue(lFirst["themeCss"].StringValue <> lSecond["themeCss"].StringValue);
        SlideFiles.WriteAtomically(lCss, '.callout { color: red; }');
        Check.IsTrue(lSecond["revision"].StringValue <> lDeck.Render(lRoot, lFolder, true)["revision"].StringValue);
        Check.AreEqual(lReference, new SlideDeck("# Translated").Render(lRoot, lFolder, false, nil, lReference)["themePackage"].StringValue);
        Check.IsFalse(assigned(new SlideDeck(SlideDeck.SetStyleReference("# Translated", "false"))
          .Render(lRoot, lFolder, false, nil, lReference)["themePackage"]));
        SlideFiles.CreateNew(Path.Combine(lRoot, "outside.svg"), "<svg/>");
        SlideFiles.WriteAtomically(lCss, '.callout { background-image: url("../outside.svg"); }');
        var lInvalid := lDeck.Render(lRoot, lFolder, true);
        Check.IsTrue(assigned(lInvalid["styleError"]));
        Check.AreEqual(lReference, lInvalid["themePackage"].StringValue);
        SlideFiles.WriteAtomically(lCss, '@import "https://example.com/theme.css";');
        Check.IsTrue(assigned(lDeck.Render(lRoot, lFolder, true)["styleError"]));
      finally
        Folder.Delete(lRoot);
      end;
    end;

    method ResolvesStyleArtWithinTheWorkspace;
    begin
      var lRoot := SlideFiles.CanonicalPath(Path.Combine(TempRoot, Guid.NewGuid.ToString));
      var lStyles := Path.Combine(lRoot, "styles");
      var lDeckFolder := Path.Combine(lRoot, "decks");
      Folder.Create(lStyles, true);
      Folder.Create(lDeckFolder, true);
      try
        var lImage := Path.Combine(lRoot, "team logo.png");
        SlideFiles.CreateNew(lImage, "test asset");
        SlideFiles.CreateNew(Path.Combine(lStyles, "team.json"),
          '{"version":1,"light":{"background":"../team logo.png","logo":"../team logo.png","textColor":"#334455"}}');
        var lDeck := new SlideDeck("---"+#10+"style: ../styles/team.json"+#10+"---"+#10+
          "# One"+#10+"---"+#10+"background: false"+#10+"---"+#10+"# Two");
        var lSlides := lDeck.Render(lRoot, lDeckFolder, false)["slides"] as JsonArray;
        var lFirst := lSlides[0] as JsonObject;
        Check.AreEqual("deck?file=team%20logo%2Epng", lFirst["background"].StringValue);
        Check.AreEqual(lFirst["background"].StringValue, lFirst["logo"].StringValue);
        Check.AreEqual("false", (lSlides[1] as JsonObject)["background"].StringValue);
        Check.IsFalse(assigned(SlideFiles.Resolve(lDeckFolder, lDeckFolder, "../team logo.png")));
      finally
        Folder.Delete(lRoot);
      end;
    end;

  end;

end.
