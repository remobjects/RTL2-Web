namespace RemObjects.Elements.Slides;

uses RemObjects.Elements.RTL.Markdown;

type
  SlideReveals = assembly class
  private

    field fPrefix := "ESPReveal" + Guid.NewGuid.ToString.Replace("-", "");
    field fReplacements := new Dictionary<String, String>;
    field fOpen := new Stack<tuple of (String, String, String)>;
    field fInQuote: Boolean;
    class field fSwitchCase := Regex.FromPattern('^<template #([0-9]{1,3})(?:-([0-9]{1,3}))?>$');
    class field fClickAt := Regex.FromPattern('^<v-click at="([0-9]{1,3})">$');
    class field fQuote := Regex.FromPattern('^<PullQuote((?: (?:inline|nomark))*)(?: style="[^"]*")?>$');
    class field fQuoteSlot := Regex.FromPattern('^<template #(source|note|after)>(.*)$');
    class field fQuoteRange := Regex.FromPattern('^<div v-click="\[([0-9]{1,3}),\s*([0-9]{1,3})\]">$');
    class field fAside := Regex.FromPattern('^<Aside(?:\s+(v-click)(?:="''\+([1-9][0-9]?)''")?)?(?:\s+title="([^"]*)")?\s*>$');
    class field fRunPanel := Regex.FromPattern('^<RunPanel\s+id="[a-zA-Z0-9_-]+"(?:\s+title="[^"]*")?(?:\s+fill)?\s*/>$');

  public

    method Marker(aBody: not nullable StringBuilder; aInitialHtml: not nullable String): not nullable String;
    begin
      result := fPrefix + fReplacements.Count.ToString;
      fReplacements[result] := aInitialHtml;
      // Keep the marker in its own paragraph so Markdown can parse the wrapped blocks normally.
      aBody.Append(#10).Append(result).Append(#10#10);
    end;

    property InSwitchCase: Boolean read (fOpen.Count > 0) and (fOpen.Peek[2] = "</template>");

    property IsOpen: Boolean read fOpen.Count > 0;

    method HideMarker(aMarker: not nullable String);
    begin
      fReplacements[aMarker] := "";
    end;

    method Append(aBody: not nullable StringBuilder; aLine: not nullable String): Boolean;
    begin
      var lKind := "";
      var lClose := "";
      case aLine of
        "<v-click>": begin lKind := "click"; lClose := "</v-click>"; end;
        "<v-after>": begin lKind := "after"; lClose := "</v-after>"; end;
        "<v-clicks>": begin lKind := "list"; lClose := "</v-clicks>"; end;
        "<div v-click>": begin lKind := "click"; lClose := "</div>"; end;
        "<div v-after>": begin lKind := "after"; lClose := "</div>"; end;
      end;
      var lQuote := fQuote.Match(aLine);
      if assigned(lQuote) then begin
        fInQuote := true;
        Marker(aBody, '<div class="pull-quote' + lQuote.Groups[1] + '">');
        exit true;
      end;
      if fInQuote then begin
        if aLine = "</PullQuote>" then begin
          fInQuote := false;
          Marker(aBody, "</div>");
          exit true;
        end;
        var lSlot := fQuoteSlot.Match(aLine);
        if assigned(lSlot) then begin
          Marker(aBody, '<div class="quote-' + lSlot.Groups[1] + '">');
          var lTail := lSlot.Groups[2] as not nullable;
          if lTail.EndsWith("</template>") then begin
            aBody.Append(lTail.Substring(0, lTail.Length - 11)).Append(#10);
            Marker(aBody, "</div>");
          end
          else
            aBody.Append(lTail).Append(#10);
          exit true;
        end;
        if aLine = "</template>" then begin
          Marker(aBody, "</div>");
          exit true;
        end;
      end;
      var lOpeningHtml := if length(lKind) > 0 then '<div data-reveal="'+lKind+'">' else "";
      if aLine = "<v-switch>" then begin
        lClose := "</v-switch>";
        lOpeningHtml := '<div class="slide-switch">';
      end
      else if (fOpen.Count > 0) and (fOpen.Peek[2] = "</v-switch>") then begin
        var lCase := fSwitchCase.Match(aLine);
        if assigned(lCase) then begin
          var lStart := Convert.ToInt32(lCase.Groups[1]);
          var lEnd := if assigned(lCase.Groups[2]) then Convert.ToInt32(lCase.Groups[2]) else lStart + 1;
          if lEnd > lStart then begin
            lClose := "</template>";
            lOpeningHtml := '<div data-switch-start="' + lStart.ToString + '" data-switch-end="' + lEnd.ToString + '">';
          end;
        end;
      end;
      var lClickAt := fClickAt.Match(aLine);
      if assigned(lClickAt) then begin
        lClose := "</v-click>";
        lOpeningHtml := '<div data-click-at="' + lClickAt.Groups[1] + '">';
      end;
      if fInQuote then begin
        var lRange := fQuoteRange.Match(aLine);
        if assigned(lRange) then begin
          lClose := "</div>";
          lOpeningHtml := '<div data-quote-start="' + lRange.Groups[1] + '" data-quote-end="' + lRange.Groups[2] + '">';
        end;
      end;
      var lAside := fAside.Match(aLine);
      if assigned(lAside) then begin
        lClose := "</Aside>";
        lOpeningHtml := '<div class="slide-aside" role="note"';
        if assigned(lAside.Groups[1]) then
          lOpeningHtml := lOpeningHtml + ' data-reveal="click" data-reveal-delay="' + coalesce(lAside.Groups[2], "1") + '"';
        lOpeningHtml := lOpeningHtml + '>';
        var lTitle := lAside.Groups[3];
        if length(lTitle) > 0 then
          lOpeningHtml := lOpeningHtml + '<div class="slide-aside-title">' +
            lTitle.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;") + '</div>';
      end;
      if fRunPanel.IsMatch(aLine) then begin
        Marker(aBody, '<p class="slide-run-output">Live output unavailable.</p>');
        exit true;
      end;
      if length(lClose) > 0 then begin
        var lKey := Marker(aBody, "<p>"+aLine.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;")+"</p>");
        fOpen.Push((lKey, lOpeningHtml, lClose));
        exit true;
      end;
      if fOpen.Count > 0 then begin
        var lOpening := fOpen.Peek;
        if aLine = lOpening[2] then begin
          fOpen.Pop;
          fReplacements[lOpening[0]] := lOpening[1];
          Marker(aBody, "</div>");
          exit true;
        end;
      end;
    end;

    method Restore(aHtml: not nullable String): not nullable String;
    begin
      result := aHtml;
      for each lReplacement in fReplacements do
        result := result.Replace("<p>"+lReplacement.Key+"</p>", lReplacement.Value);
    end;

  end;

  SlideBlock = assembly class
  public
    property Metadata := new Dictionary<String, String>;
    property Source: not nullable String := "";
    property StartLine: Integer;
    property Hidden: Boolean read Metadata["hide"]:ToLowerInvariant = "true";
  end;

  SlideDeck = public class
  private

    field fHeader := new Dictionary<String, String>;
    field fSlides := new List<SlideBlock>;
    field fDiagnostics := new JsonArray;
    field fRevision: not nullable String;

    class field fMetadataKey := Regex.FromPattern("^[A-Za-z][A-Za-z0-9_-]*$");
    class field fClock := Regex.FromPattern("^([0-9]+):([0-5][0-9])$");
    class field fDuration := Regex.FromPattern("^([0-9]+) *(s|m|min|h)?$");
    class field fColor := Regex.FromPattern("^#[0-9A-Fa-f]{6}$");
    class field fInlineHtml := Regex.FromPattern('^(?:<(?:span|strong)(?:\s+class\s*=\s*(?:"[a-z0-9_!:.&\[\]-]+(?:[ \t]+[a-z0-9_!:.&\[\]-]+)*"|''[a-z0-9_!:.&\[\]-]+(?:[ \t]+[a-z0-9_!:.&\[\]-]+)*''|[a-z0-9_!:.&\[\]-]+))?\s*>|<span v-click(?:\.hide)?="[0-9]{1,3}">|</(?:span|strong)\s*>|</?(?:small|em)\s*>|<br\s*/?>)$');
    class field fBlockHtml := Regex.FromPattern('^<div(?:\s+class\s*=\s*(?:"[a-z0-9_!:.&\[\]-]+(?:[ \t]+[a-z0-9_!:.&\[\]-]+)*"|''[a-z0-9_!:.&\[\]-]+(?:[ \t]+[a-z0-9_!:.&\[\]-]+)*''|[a-z0-9_!:.&\[\]-]+))?(?:\s+v-click="[0-9]{1,3}")?\s*>$');

    class method ReadFrontmatter(aLines: not nullable ImmutableList<String>; aStart: Integer; aValues: not nullable Dictionary<String, String>): Integer;
    begin
      for i := aStart to aLines.Count - 1 do begin
        var lLine := aLines[i].TrimEnd;
        if lLine = "---" then
          exit if aValues.Count > 0 then i else -1;
        if (length(lLine.Trim) = 0) or lLine.TrimStart.StartsWith("#") or lLine.StartsWith(" ") then
          continue;
        var lColon := lLine.IndexOf(":");
        if (lColon < 1) or not fMetadataKey.IsMatch(lLine.Substring(0, lColon).Trim as not nullable) then
          exit -1;
        aValues[lLine.Substring(0, lColon).Trim] := lLine.Substring(lColon + 1).Trim.Trim('"', '''');
      end;
      exit -1;
    end;

    class method FenceWidth(aLine: not nullable String): Integer;
    begin
      if (length(aLine) = 0) or not (aLine[0] in ['`', '~']) then
        exit 0;
      for i := 0 to length(aLine) - 1 do begin
        if aLine[i] <> aLine[0] then
          break;
        inc(result);
      end;
      if result < 3 then
        result := 0;
    end;

    method AddBlock(aBlock: not nullable SlideBlock; aBody: not nullable StringBuilder);
    begin
      aBlock.Source := (aBody.ToString as String).TrimEnd as not nullable;
      if length(aBlock.Source) > 0 then
        fSlides.Add(aBlock);
    end;

    class method Duration(aValue: nullable String): nullable Integer;
    begin
      if not assigned(aValue) then
        exit;
      var lValue := aValue.ToLower as not nullable;
      var lMatch := fClock.Match(lValue);
      var lSeconds: Int64;
      if assigned(lMatch) then begin
        var lMinutes := Convert.TryToInt32(lMatch.Groups[1]);
        if not assigned(lMinutes) then
          exit;
        lSeconds := Int64(lMinutes as not nullable) * 60 + Convert.ToInt32(lMatch.Groups[2]);
      end
      else begin
        lMatch := fDuration.Match(lValue);
        if not assigned(lMatch) then
          exit;
        var lNumber := Convert.TryToInt32(lMatch.Groups[1]);
        if not assigned(lNumber) then
          exit;
        var lUnit := lMatch.Groups[2];
        var lMultiplier := if lUnit = "h" then 3600 else if lUnit in ["m", "min"] then 60 else 1;
        lSeconds := Int64(lNumber as not nullable) * lMultiplier;
      end;
      if (lSeconds > 0) and (lSeconds <= 2147483647) then
        result := Int32(lSeconds);
    end;

    class method MetadataText(aValues: not nullable Dictionary<String, String>): not nullable String;
    begin
      var lText := new StringBuilder;
      for each lValue in aValues do
        lText.Append(lValue.Key).Append(": ").Append(lValue.Value).Append(#10);
      exit lText.ToString as not nullable;
    end;

    class method ApplyMetadata(aValues: not nullable Dictionary<String, String>; aChanges: not nullable JsonObject);
    begin
      for each lKey in aChanges.Keys do begin
        if not fMetadataKey.IsMatch(lKey) then
          raise new Exception("Invalid front matter key: " + lKey);
        var lValue := aChanges[lKey];
        if not assigned(lValue) or (lValue.NodeKind = JsonNodeKind.Null) then begin
          aValues.Remove(lKey);
          continue;
        end;
        if not (lValue.NodeKind in [JsonNodeKind.String, JsonNodeKind.Boolean, JsonNodeKind.Integer]) then
          raise new Exception("Front matter values must be strings, booleans, integers, or null.");
        var lText := if lValue.NodeKind = JsonNodeKind.String then lValue.StringValue else lValue.ToJsonString;
        if lText.Contains(#10) or lText.Contains(#13) then
          raise new Exception("Front matter values must be on one line.");
        aValues[lKey] := lText;
      end;
    end;

    class method CheckedMarkdown(aValue: not nullable String): not nullable String;
    begin
      if length(aValue.Trim) = 0 then
        raise new Exception("Slide Markdown cannot be empty.");
      var lCheck := new SlideDeck(aValue);
      if (lCheck.fSlides.Count <> 1) or (lCheck.fHeader.Count <> 0) or (lCheck.fDiagnostics.Count <> 0) then
        raise new Exception("Supply one slide body without a separator or front matter.");
      exit aValue.TrimEnd as not nullable;
    end;

    class method RequiredString(aObject: not nullable JsonObject; aKey: not nullable String): not nullable String;
    begin
      var lValue := aObject[aKey];
      if lValue:NodeKind <> JsonNodeKind.String then
        raise new Exception("Expected a string for " + aKey);
      exit lValue.StringValue as not nullable;
    end;

    class method RequiredIndex(aObject: not nullable JsonObject; aKey: not nullable String; aCount: Integer): Integer;
    begin
      var lValue := aObject[aKey];
      if lValue:NodeKind <> JsonNodeKind.Integer then
        raise new Exception("Expected a one-based integer for " + aKey);
      var lIndex := lValue.IntegerValue;
      if (lIndex < 1) or (lIndex > aCount) then
        raise new Exception("Slide number out of range: " + lIndex.ToString);
      exit Int32(lIndex - 1);
    end;

    class method RenderBody(aSource: not nullable String; aOptions: not nullable MarkdownOptions; aIncludeNotes: Boolean;
      aLayout: not nullable String; aThemeLayouts: nullable JsonObject; aContent: not nullable SlideContent): not nullable JsonObject;
    begin
      var lBody := new StringBuilder;
      var lNotes := new StringBuilder;
      var lReveals := new SlideReveals;
      var lFence := "";
      var lComment := false;
      var lDiagnostics := new JsonArray;
      var lSlots := SlideContent.Slots(aLayout, aThemeLayouts);
      var lAllowed := new HashSet<String>;
      lAllowed.Add("default");
      if assigned(lSlots) then
        for each lAllowedSlot in lSlots do
          lAllowed.Add(lAllowedSlot.StringValue);
      var lSeen := new HashSet<String>;
      var lSlot := "default";
      var lSlotOpen := false;
      var lSlotMarker: nullable String;
      var lHasSlots := assigned(lSlots);
      var lInvalidSlot := false;
      var lIncludeError := false;
      if not assigned(lSlots) and not SlideContent.IsBuiltin(aLayout) then
        lDiagnostics.Add("Unknown layout: " + aLayout + ". Showing content in reading order.");

      var lOpenSlot: block := method begin
        if not lSlotOpen then begin
          lSlotMarker := lReveals.Marker(lBody, '<div class="slide-slot" data-slot="' + lSlot + '">');
          lSlotOpen := true;
          lSeen.Add(lSlot);
        end;
      end;
      var lLines := aSource.Split(#10);
      var lIndex := 0;
      while lIndex < length(lLines) do begin
        var lLine := lLines[lIndex];
        inc(lIndex);
        if lReveals.InSwitchCase and (length(lFence) = 0) and (lLine.StartsWith("* ") or lLine.StartsWith("- ")) then
          while (lIndex < length(lLines)) and lLines[lIndex].StartsWith("  <br/>") do begin
            lLine := lLine + lLines[lIndex].TrimStart;
            inc(lIndex);
          end;
        var lTrim := lLine.TrimStart as not nullable;
        var lWidth := if length(lLine) - length(lTrim) < 4 then FenceWidth(lTrim) else 0;
        if not lComment and (lWidth > 0) then begin
          if (length(lFence) = 0) and ((lTrim[0] <> '`') or not lTrim.Substring(lWidth).Contains("`")) then
            lFence := lTrim.Substring(0, lWidth)
          else if lTrim.StartsWith(lFence) and (length(lFence) > 0) and (length(lTrim.Substring(lWidth).Trim) = 0) then
            lFence := "";
        end;
        if lComment then begin
          var lEnd := lLine.IndexOf("-->");
          lComment := lEnd < 0;
          lNotes.Append(if lComment then lLine else lLine.Substring(0, lEnd)).Append(#10);
        end
        else if (length(lFence) = 0) and lTrim.StartsWith("<!--") and
          (not lTrim.Contains("-->") or lTrim.TrimEnd.EndsWith("-->")) then begin
          lNotes := new StringBuilder;
          var lEnd := lTrim.IndexOf("-->");
          lComment := lEnd < 0;
          lNotes.Append(if lComment then lTrim.Substring(4) else lTrim.Substring(4, lEnd - 4)).Append(#10);
        end
        else begin
          if length(lTrim) > 0 then
            lNotes := new StringBuilder;
          var lDirective := (length(lFence) = 0) and (lLine = lTrim);
          var lTrimmed := lTrim.TrimEnd as not nullable;
          var lNamedSlot := if lDirective then SlideContent.SlotName(lTrimmed) else nil;
          if assigned(lNamedSlot) and not lReveals.IsOpen then begin
            lHasSlots := true;
            if lSlotOpen then
              lReveals.Marker(lBody, "</div>");
            lSlotOpen := false;
            lSlot := lNamedSlot;
            if not lAllowed.Contains(lSlot) or lSeen.Contains(lSlot) then begin
              lDiagnostics.Add("Unknown or repeated slot '" + lSlot + "' for layout " + aLayout + ". Showing content in reading order.");
              lInvalidSlot := true;
            end;
            continue;
          end;
          if assigned(lNamedSlot) then
            lDiagnostics.Add("Close the reveal before starting slot '" + lNamedSlot + "'.");
          if length(lTrim) > 0 then
            lOpenSlot();
          if lDirective and (lTrimmed.StartsWith("<BarChart ") or lTrimmed.StartsWith("<ChartLegend ")) then begin
            var lEnd := lIndex;
            var lTag := new StringBuilder;
            lTag.Append(lTrimmed);
            while not lLines[lEnd-1].TrimEnd.EndsWith("/>") and (lEnd < length(lLines)) and
              (length(lLines[lEnd].Trim) > 0) and not lLines[lEnd].TrimStart.StartsWith("<") do begin
              lTag.Append(#10).Append(lLines[lEnd]);
              inc(lEnd);
            end;
            var lChart := SlideChart.Render(lTag.ToString);
            if assigned(lChart) then begin
              lReveals.Marker(lBody, lChart);
              lIndex := lEnd;
              continue;
            end;
          end;
          if lDirective and ((lTrimmed = "<<<") or lTrimmed.StartsWith("<<< ") or lTrimmed.StartsWith("<<<" + #9)) then begin
            var lFailed: Boolean;
            lReveals.Marker(lBody, aContent.IncludeCode(lTrimmed, lDiagnostics, out lFailed));
            lIncludeError := lIncludeError or lFailed;
          end
          else if not lDirective or not lReveals.Append(lBody, lTrimmed) then
            lBody.Append(lLine).Append(#10);
        end;
      end;
      if lSlotOpen then begin
        if lHasSlots then
          lReveals.Marker(lBody, "</div>")
        else
          lReveals.HideMarker(lSlotMarker as not nullable);
      end;
      var lHtml := lReveals.Restore(Markdown.ToHtml(lBody.ToString, aOptions));
      if assigned(lSlots) and not lInvalidSlot then
        lHtml := '<div class="slide-slot-grid">' + lHtml + '</div>';
      result := new JsonObject;
      result["html"] := lHtml;
      if aIncludeNotes and (lDiagnostics.Count > 0) then
        result["diagnostics"] := lDiagnostics;
      if lIncludeError then
        result["includeError"] := true;
      if aIncludeNotes and not lComment and (length((lNotes.ToString as String).Trim) > 0) then
        result["notes"] := Markdown.ToHtml(lNotes.ToString, aOptions);
    end;

  public

    constructor(aSource: not nullable String);
    begin
      fRevision := SlideFiles.Revision(aSource);
      var lLines := aSource.TrimStart(#$FEFF).Replace(#13#10, #10).Replace(#13, #10).Split(#10);
      var lBlock := new SlideBlock;
      var lBody := new StringBuilder;
      var lFence := "";
      var lComment := false;
      var i := 0;
      if (lLines.Count > 0) and (lLines[0] = "---") then begin
        var lEnd := ReadFrontmatter(lLines, 1, fHeader);
        if lEnd >= 0 then begin
          i := lEnd + 1;
          lBlock.Metadata["layout"] := fHeader["layout"];
          lBlock.Metadata["duration"] := fHeader["slideDuration"];
          if fHeader.ContainsKey("hide") then begin
            lBlock.Metadata["hide"] := fHeader["hide"];
            fHeader.Remove("hide");
          end;
          fHeader.Remove("layout");
          fHeader.Remove("slideDuration");
        end
        else
          fHeader.RemoveAll;
      end;
      while i < lLines.Count do begin
        var lLine := lLines[i];
        var lTrim := lLine.TrimStart as not nullable;
        var lWidth := if length(lLine) - length(lTrim) < 4 then FenceWidth(lTrim) else 0;
        if lComment then
          lComment := not lLine.Contains("-->")
        else if lWidth > 0 then begin
          if (length(lFence) = 0) and ((lTrim[0] <> '`') or not lTrim.Substring(lWidth).Contains("`")) then
            lFence := lTrim.Substring(0, lWidth)
          else if (length(lFence) > 0) and lTrim.StartsWith(lFence) and (length(lTrim.Substring(lWidth).Trim) = 0) then
            lFence := "";
        end
        else if (length(lFence) = 0) and lTrim.StartsWith("<!--") then
          lComment := not lTrim.Contains("-->")
        else if (length(lFence) = 0) and (lLine.TrimEnd = "---") then begin
          AddBlock(lBlock, lBody);
          lBlock := new SlideBlock(StartLine := i);
          lBody := new StringBuilder;
          var lEnd := ReadFrontmatter(lLines, i+1, lBlock.Metadata);
          if lEnd >= 0 then
            i := lEnd
          else
            lBlock.Metadata.RemoveAll;
          inc(i);
          continue;
        end;
        lBody.Append(lLine).Append(#10);
        inc(i);
      end;
      AddBlock(lBlock, lBody);
      if length(lFence) > 0 then
        fDiagnostics.Add("Unclosed code fence.");
      if lComment then
        fDiagnostics.Add("Unclosed HTML comment.");
    end;

    property Revision: not nullable String read fRevision;
    property Diagnostics: not nullable JsonArray read fDiagnostics;
    property Count: Integer read fSlides.Count;

    // The editor supplies a zero-based logical line; presentation numbers start at one.
    method SlideNumberForSourceLine(aLine: Integer): Integer;
    begin
      for each lSlide in fSlides do begin
        if lSlide.Hidden then
          continue;
        if (result > 0) and (aLine < lSlide.StartLine) then
          break;
        inc(result);
      end;
    end;

    method HasSamePresentationOrder(aOther: not nullable SlideDeck): Boolean; assembly;
    begin
      if Count <> aOther.Count then
        exit false;
      for each lSlide in fSlides index i do
        if lSlide.Hidden <> aOther.fSlides[i].Hidden then
          exit false;
      exit true;
    end;

    method AuthoredSlideForSourceLine(aLine: Integer): Integer;
    begin
      for each lSlide in fSlides do begin
        if (result > 0) and (aLine < lSlide.StartLine) then
          break;
        inc(result);
      end;
    end;

    method ReadSlide(aNumber: Integer): not nullable JsonObject;
    begin
      if (aNumber < 1) or (aNumber > Count) then
        raise new Exception("Slide number is outside this deck.");
      var lSlide := fSlides[aNumber - 1];
      var lNotes := NotesIndex(lSlide.Source);
      result := new JsonObject;
      result["slide"] := aNumber;
      result["markdown"] := if lNotes < 0 then lSlide.Source else lSlide.Source.Substring(0, lNotes).TrimEnd;
      result["notes"] := if lNotes < 0 then "" else lSlide.Source.Substring(lNotes + 4, lSlide.Source.TrimEnd.Length - lNotes - 7).Trim;
      var lMetadata := new JsonObject;
      for each lEntry in lSlide.Metadata do
        lMetadata[lEntry.Key] := lEntry.Value;
      result["frontMatter"] := lMetadata;
    end;

    method Outline: not nullable JsonArray;
    begin
      result := new JsonArray;
      for each lSlide in fSlides index i do begin
        var lItem := new JsonObject;
        lItem["slide"] := i+1;
        for each lLine in lSlide.Source.Split(#10) do begin
          if lLine.StartsWith("# ") then begin
            lItem["title"] := lLine.Substring(2).Trim;
            break;
          end;
        end;
        result.Add(lItem);
      end;
    end;

    method Apply(aChanges: not nullable JsonArray): not nullable String;
    begin
      var lDraft := new SlideDeck(Serialize);
      for each lChangeNode in aChanges do begin
        if not (lChangeNode is JsonObject) then
          raise new Exception("Each operation must be an object.");
        var lChange := lChangeNode as JsonObject;
        var lOperation := RequiredString(lChange, "op");
        if lOperation = "deck" then begin
          if not (lChange["frontMatter"] is JsonObject) then
            raise new Exception("Expected a frontMatter object.");
          ApplyMetadata(lDraft.fHeader, lChange["frontMatter"] as JsonObject);
          continue;
        end;
        if lOperation = "insert" then begin
          var lNew := new SlideBlock(Source := CheckedMarkdown(RequiredString(lChange, "markdown")));
          if assigned(lChange["notes"]) then
            lNew.Source := EditNotes(lNew.Source, RequiredString(lChange, "notes"));
          if assigned(lChange["frontMatter"]) then begin
            if not (lChange["frontMatter"] is JsonObject) then
              raise new Exception("Expected a frontMatter object.");
            ApplyMetadata(lNew.Metadata, lChange["frontMatter"] as JsonObject);
          end;
          lDraft.fSlides.Insert(RequiredIndex(lChange, "slide", lDraft.Count + 1), lNew);
          continue;
        end;

        var lIndex := RequiredIndex(lChange, "slide", lDraft.Count);
        var lSlide := lDraft.fSlides[lIndex];
        case lOperation of
          "delete": lDraft.fSlides.RemoveAt(lIndex);
          "move": begin
            var lDestination := RequiredIndex(lChange, "to", lDraft.Count);
            lDraft.fSlides.RemoveAt(lIndex);
            lDraft.fSlides.Insert(lDestination, lSlide);
          end;
          "update", "replace": begin
            if assigned(lChange["markdown"]) or (lOperation = "replace") then begin
              var lSource := CheckedMarkdown(RequiredString(lChange, "markdown"));
              if not assigned(lChange["notes"]) and (NotesIndex(lSource) < 0) then begin
                var lNotesIndex := NotesIndex(lSlide.Source);
                if lNotesIndex >= 0 then
                  lSource := lSource + #10#10 + lSlide.Source.Substring(lNotesIndex);
              end;
              lSlide.Source := lSource;
            end;
            if assigned(lChange["notes"]) then
              lSlide.Source := EditNotes(lSlide.Source, RequiredString(lChange, "notes"));
            if assigned(lChange["frontMatter"]) then begin
              if not (lChange["frontMatter"] is JsonObject) then
                raise new Exception("Expected a frontMatter object.");
              ApplyMetadata(lSlide.Metadata, lChange["frontMatter"] as JsonObject);
            end;
          end;
          else raise new Exception("Unknown slide operation: " + lOperation);
        end;
      end;
      if lDraft.Count = 0 then
        raise new Exception("A deck must have at least one slide.");
      exit lDraft.Serialize;
    end;

    method Serialize: not nullable String;
    begin
      var lText := new StringBuilder;
      if fHeader.Count > 0 then
        lText.Append("---").Append(#10).Append(MetadataText(fHeader)).Append("---").Append(#10#10)
      else if (fSlides.Count > 0) and (fSlides[0].Metadata.Count > 0) then
        lText.Append("---").Append(#10).Append("title: Slides").Append(#10).Append("---").Append(#10#10);
      for each lSlide in fSlides index i do begin
        if (i > 0) or (lSlide.Metadata.Count > 0) then
          lText.Append("---").Append(#10);
        if lSlide.Metadata.Count > 0 then
          lText.Append(MetadataText(lSlide.Metadata)).Append("---").Append(#10);
        if (i > 0) or (lSlide.Metadata.Count > 0) then
          lText.Append(#10);
        lText.Append(lSlide.Source.TrimStart(#10)).Append(#10);
        if i + 1 < fSlides.Count then
          lText.Append(#10);
      end;
      exit lText.ToString as not nullable;
    end;

    method HeaderValue(aKey: not nullable String): nullable String;
    begin
      exit fHeader[aKey];
    end;

    property StyleReference: nullable String read fHeader["style"];
    property Language: nullable String read fHeader["language"];
    property TranslationLanguages: nullable String read fHeader["translations"];

    class field fSplitLanguage := Regex.FromPattern("^[a-z]{2,3}(-[a-z0-9]{2,8})*$"); private;
    property SplitLanguages: ImmutableList<String> read GetSplitLanguages(false);
    property AudienceGridLanguages: ImmutableList<String> read GetSplitLanguages(true);
    method GetSplitLanguages(aRequireGrid: Boolean): not nullable List<String>; private;
    begin
      result := new List<String>;
      for each lEntry in coalesce(fHeader["split"], "").Split(',') do begin
        var lCode := lEntry.Trim.ToLowerInvariant;
        if fSplitLanguage.IsMatch(lCode) and not result.Contains(lCode) then result.Add(lCode);
        if not aRequireGrid and (result.Count = 4) then break;
      end;
      if aRequireGrid and ((result.Count < 2) or (result.Count > 4)) then result.RemoveAll;
    end;

    property DubbingEnabled: Boolean read (fHeader["dubbing"]:ToLowerInvariant = "true");
    property CaptionsEnabled: Boolean read (fHeader["captions"]:ToLowerInvariant = "true");
    property TranslationLanguage: nullable String read fHeader["translation"];

    class method SetStyleReference(aSource: not nullable String; aReference: not nullable String): not nullable String;
    begin
      if aReference.Contains(#10) or aReference.Contains(#13) or (length(aReference.Trim) = 0) then
        raise new Exception("Use a single-line style path.");
      var lFields := new Dictionary<String, String>;
      lFields["style"] := aReference;
      exit SetHeaderFields(aSource, lFields);
    end;

    class method SetTranslationLanguage(aSource, aLanguage: not nullable String): not nullable String;
    begin
      if aLanguage.Contains(#10) or aLanguage.Contains(#13) then
        raise new Exception("Use a single-line translation language.");
      var lFields := new Dictionary<String, String>;
      lFields["translation"] := aLanguage;
      exit SetHeaderFields(aSource, lFields);
    end;

    class method SetCaptionSettings(aSource: not nullable String; aDubbing, aCaptions: Boolean; aLanguages: not nullable String): not nullable String;
    begin
      if aLanguages.Contains(#10) or aLanguages.Contains(#13) then
        raise new Exception("Use a single-line translation language.");
      var lFields := new Dictionary<String, String>;
      lFields["captions"] := if aCaptions then "true" else "false";
      lFields["dubbing"] := if aDubbing then "true" else "false";
      lFields["translation"] := aLanguages;
      exit SetHeaderFields(aSource, lFields);
    end;

  private
    class method SetHeaderFields(aSource: not nullable String; aFields: not nullable Dictionary<String, String>): not nullable String;
    begin
      var lBOM := if aSource.StartsWith(#$FEFF) then #$FEFF else "";
      var lSource := aSource.TrimStart(#$FEFF) as not nullable;
      var lBreak := if lSource.Contains(#13#10) then #13#10 else if lSource.Contains(#10) or not lSource.Contains(#13) then #10 else #13;
      var lLines := lSource.Split(lBreak);
      var lHeader := new Dictionary<String, String>;
      var lEnd := if lLines[0] = "---" then ReadFrontmatter(lLines, 1, lHeader) else -1;
      var lText := new StringBuilder;
      lText.Append(lBOM).Append("---");
      for each lKey in aFields.Keys do
        lText.Append(lBreak).Append(lKey).Append(": ").Append(aFields[lKey]);
      if lEnd < 0 then
        exit lText.ToString + lBreak + "---" + lBreak + lBreak + lSource;
      for each lLine in lLines index i do begin
        if i = 0 then
          continue;
        var lColon := lLine.IndexOf(":");
        if (i < lEnd) and not lLine.StartsWith(" ") and (lColon > 0) and aFields.ContainsKey(lLine.Substring(0, lColon).Trim) then
          continue;
        lText.Append(lBreak).Append(lLine);
      end;
      exit lText.ToString as not nullable;
    end;

  public
    method Render(aRoot: not nullable String; aFolder: not nullable String; aIncludeNotes: Boolean;
      aEncodeAsset: nullable SlideAssetEncoder := nil; aInheritedStyle: nullable String := nil): not nullable JsonObject;
    begin
      exit Render(aRoot, aFolder, aIncludeNotes, aEncodeAsset, aInheritedStyle, aFolder);
    end;

    method Render(aRoot, aFolder: not nullable String; aIncludeNotes: Boolean; aEncodeAsset: nullable SlideAssetEncoder;
      aInheritedStyle: nullable String; aInheritedFolder: not nullable String): not nullable JsonObject;
    begin
      exit Render(aRoot, aFolder, aIncludeNotes, aEncodeAsset, aInheritedStyle, aInheritedFolder, 0);
    end;

    method Render(aRoot, aFolder: not nullable String; aIncludeNotes: Boolean; aEncodeAsset: nullable SlideAssetEncoder;
      aInheritedStyle: nullable String; aInheritedFolder: not nullable String; aSlide: Integer): not nullable JsonObject;
    begin
      if (aSlide < 0) or (aSlide > Count) then
        raise new Exception("Slide number is outside this deck.");
      if (aSlide > 0) and fSlides[aSlide - 1].Hidden then
        raise new Exception("Hidden slides have no audience preview.");
      var lStyle: nullable JsonObject;
      var lThemePackage: nullable SlideTheme;
      var lStyleFolder := if not assigned(StyleReference) and assigned(aInheritedStyle) then aInheritedFolder else aFolder;
      var lStyleError: nullable String;
      var lRevision := fRevision;
      var lReference := coalesce(StyleReference, aInheritedStyle);
      if assigned(lReference) and (lReference <> "false") then begin
        try
          if lReference.EndsWith(SlideTheme.Extension, true) then begin
            if lReference.StartsWith("/") or lReference.Contains(":") or lReference.Contains("\") or lReference.Contains(#0) then
              raise new Exception("Use a deck-relative path to the theme package.");
            lThemePackage := new SlideTheme(aRoot, SlideFiles.ResourcePath(lStyleFolder, lReference), aEncodeAsset);
            lStyle := lThemePackage.Manifest;
            lRevision := SlideFiles.Revision(fRevision + lThemePackage.Revision);
          end
          else begin
            var lStylePath := SlideFiles.Resolve(aRoot, lStyleFolder, lReference);
            if not assigned(lStylePath) or not lStylePath.EndsWith(".json", true) then
              raise new Exception("Style file is missing or outside the workspace.");
            var lText := File.ReadText(lStylePath) as not nullable;
            lRevision := SlideFiles.Revision(fRevision + lText);
            lStyle := ParseStyle(lText);
            lStyleFolder := Path.GetParentDirectory(lStylePath) as not nullable;
          end;
        except
          on E: Exception do begin
            lStyleError := E.Message;
            lRevision := SlideFiles.Revision(lRevision + lStyleError);
          end;
        end;
      end;

      var lOptions := MarkdownOptions.GitHub;
      lOptions.AllowInlineHtml := aTag -> fInlineHtml.IsMatch(aTag.ToLowerInvariant as not nullable);
      lOptions.AllowBlockHtml := aTag -> fBlockHtml.IsMatch(aTag.ToLowerInvariant as not nullable);
      lOptions.RewriteUrl := aUrl -> coalesce(SlideFiles.ImageUrl(aRoot, aFolder, aUrl, aEncodeAsset),
        if assigned(SlideFiles.ContentType(aUrl)) then "" else nil);
      var lSlides := new JsonArray;
      var lContent := new SlideContent(aRoot, aFolder);
      var lThemeLayouts := if assigned(lThemePackage) then lThemePackage.Manifest["layouts"] as nullable JsonObject else nil;
      for each lSlide in fSlides index i do begin
        if ((aSlide > 0) and (i + 1 <> aSlide)) or lSlide.Hidden then
          continue;
        var lLayout := coalesce(lSlide.Metadata["layout"], "default") as not nullable;
        var lRendered := RenderBody(lSlide.Source, lOptions, aIncludeNotes, lLayout, lThemeLayouts, lContent);
        var lTheme := coalesce(lSlide.Metadata["theme"], fHeader["theme"]);
        if not (lTheme in ["light", "dark"]) then
          lTheme := if lLayout in ["cover", "section"] then "dark" else "light";
        if (fHeader["theme"] = "ekon") and not assigned(lReference) then
          lRendered["ekon"] := true;
        lRendered["layout"] := lLayout;
        lRendered["theme"] := lTheme as not nullable;
        var lVariant := if assigned(lStyle) then lStyle[lTheme] as nullable JsonObject else nil;
        if assigned(lVariant) then
          lRendered["style"] := lVariant;

        var lLogo := coalesce(lSlide.Metadata["logo"], fHeader["logo"]);
        var lStyleLogo := if assigned(lVariant) then lVariant["logo"]:StringValue else nil;
        var lLogoURL := if assigned(lLogo) then SlideFiles.ImageUrl(aRoot, aFolder, lLogo, aEncodeAsset)
          else if assigned(lThemePackage) then lThemePackage.Asset(lStyleLogo)
          else SlideFiles.ImageUrl(aRoot, lStyleFolder, lStyleLogo, aEncodeAsset);
        if assigned(lLogoURL) then
          lRendered["logo"] := lLogoURL;
        var lBackground := coalesce(lSlide.Metadata["background"], fHeader["background"]);
        var lStyleBackground := if assigned(lVariant) then lVariant["background"]:StringValue else nil;
        var lBackgroundURL := if assigned(lBackground) then SlideFiles.ImageUrl(aRoot, aFolder, lBackground, aEncodeAsset)
          else if assigned(lThemePackage) then lThemePackage.Asset(lStyleBackground)
          else SlideFiles.ImageUrl(aRoot, lStyleFolder, lStyleBackground, aEncodeAsset);
        if assigned(lBackgroundURL) then
          lRendered["background"] := lBackgroundURL
        else if (lBackground = "false") or (not assigned(lBackground) and ((if assigned(lVariant) then lVariant["background"]:StringValue else nil) = "false")) then
          lRendered["background"] := "false";

        var lDuration := Duration(lSlide.Metadata["duration"]);
        if assigned(lDuration) then
          lRendered["duration"] := lDuration as not nullable;
        lSlides.Add(lRendered);
      end;
      result := new JsonObject;
      result["revision"] := lContent.Revision(lRevision);
      result["title"] := coalesce(fHeader["title"], "Slides") as not nullable;
      result["slides"] := lSlides;
      if assigned(lThemePackage) then begin
        result["themePackage"] := lReference as not nullable;
        if assigned(lThemePackage.Css) then
          result["themeCss"] := lThemePackage.Css as not nullable;
      end;
      if assigned(lStyleError) and (lReference:EndsWith(SlideTheme.Extension, true) = true) then
        result["themePackage"] := lReference as not nullable;
      var lDuration := Duration(fHeader["duration"]);
      if assigned(lDuration) then
        result["duration"] := lDuration as not nullable;
      if aIncludeNotes then begin
        if fHeader["presentationTimer"]:ToLowerInvariant = "false" then
          result["presentationTimer"] := false;
        if fHeader["slideTimer"]:ToLowerInvariant = "false" then
          result["slideTimer"] := false;
      end;
      if assigned(lStyleError) then
        result["styleError"] := lStyleError;
    end;

    class method ParseStyle(aSource: not nullable String; aThemePackage: Boolean := false): not nullable JsonObject;
    begin
      var lStyle := JsonObject.TryFromString(aSource);
      if not assigned(lStyle) or (lStyle["version"]:NodeKind <> JsonNodeKind.Integer) or (lStyle["version"].IntegerValue <> 1) then
        raise new Exception("Styles require a JSON object with version 1.");
      for each lKey in lStyle.Keys do begin
        if aThemePackage and (lKey = "layouts") then begin
          SlideContent.ValidateLayouts(lStyle[lKey]);
          continue;
        end;
        if aThemePackage and (lKey = "stylesheet") then begin
          if (lStyle[lKey]:NodeKind <> JsonNodeKind.String) or (length(lStyle[lKey]:StringValue) = 0) then
            raise new Exception("Theme stylesheet must be a package-relative path.");
          continue;
        end;
        if lKey in ["version", "name"] then begin
          if (lKey = "name") and (lStyle[lKey]:NodeKind <> JsonNodeKind.String) then
            raise new Exception("Style name must be a string.");
          continue;
        end;
        if not (lKey in ["light", "dark"]) or not (lStyle[lKey] is JsonObject) then
          raise new Exception("Unknown or invalid style variant: " + lKey);
        var lVariant := lStyle[lKey] as JsonObject;
        for each lField in lVariant.Keys do begin
          var lValue := lVariant[lField];
          if not assigned(lValue) then
            raise new Exception("Empty style field: " + lField);
          case lField of
            "backgroundColor", "textColor", "accentColor": begin
              if (lValue.NodeKind <> JsonNodeKind.String) or not fColor.IsMatch(lValue.StringValue as not nullable) then
                raise new Exception(lField + " must be a six-digit hex color.");
            end;
            "font", "headingFont": begin
              if (lValue.NodeKind <> JsonNodeKind.String) or not (lValue.StringValue in ["myriad", "system", "serif", "mono"]) then
                raise new Exception(lField + " must be myriad, system, serif, or mono.");
            end;
            "scale", "spacing": begin
              if (lValue.NodeKind <> JsonNodeKind.Integer) or (lValue.IntegerValue < 70) or (lValue.IntegerValue > 150) then
                raise new Exception(lField + " must be a percentage from 70 through 150.");
            end;
            "background", "logo": begin
              if lValue.NodeKind <> JsonNodeKind.String then
                raise new Exception(lField + " must be an image path or the string false.");
            end;
            else raise new Exception("Unknown style field: " + lField);
          end;
        end;
      end;
      exit lStyle as not nullable;
    end;

  private

    class method NotesIndex(aSource: not nullable String): Integer;
    begin
      var lTrim := aSource.TrimEnd;
      if not lTrim.EndsWith("-->") then
        exit -1;
      var lIndex := lTrim.LastIndexOf("<!--");
      if (lIndex >= 0) and ((lIndex = 0) or (lTrim[lIndex - 1] = #10)) then
        exit lIndex;
      exit -1;
    end;

    class method EditNotes(aSource: not nullable String; aNotes: not nullable String): not nullable String;
    begin
      if aNotes.Contains("-->") then
        raise new Exception("Notes cannot contain a comment terminator.");
      var lIndex := NotesIndex(aSource);
      result := if lIndex >= 0 then aSource.Substring(0, lIndex).TrimEnd as not nullable else aSource;
      if length(aNotes.Trim) > 0 then
        result := result + #10#10 + "<!--" + #10 + aNotes + #10 + "-->";
    end;

  end;

end.
