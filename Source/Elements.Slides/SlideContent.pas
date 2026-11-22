namespace RemObjects.Elements.Slides;

type
  SlideContent = assembly class
  private

    class field fName := Regex.FromPattern('^[a-z][a-z0-9-]*$');
    class field fSlot := Regex.FromPattern('^::([a-z][a-z0-9-]*)::$');
    class field fInclude := Regex.FromPattern('^<<<\s+(?:"([^"]+)"|''([^'']+)''|([^\s"''{}]+))\s*(.*)$');
    class field fLanguage := Regex.FromPattern('^[a-zA-Z0-9_#+.-]+$');
    class field fIncludeOption := Regex.FromPattern('^\{([^{}]*)\}\s*(.*)$');
    class field fHighlight := Regex.FromPattern('^[0-9,|* -]+$');
    field fRoot: not nullable String;
    field fFolder: not nullable String;
    field fSources := new Dictionary<String, String>;
    field fRevisions := new StringBuilder;

  public

    constructor(aRoot: not nullable String; aFolder: not nullable String);
    begin
      fRoot := aRoot;
      fFolder := aFolder;
    end;

    method Revision(aBase: not nullable String): not nullable String;
    begin
      exit if fSources.Count > 0 then SlideFiles.Revision(aBase + fRevisions.ToString) else aBase;
    end;

    class method SlotName(aLine: not nullable String): nullable String;
    begin
      exit fSlot.Match(aLine):Groups[1];
    end;

    class method Slots(aLayout: not nullable String; aThemeLayouts: nullable JsonObject): nullable JsonArray;
    begin
      case aLayout of
        "two-cols": exit JsonArray.TryFromString('["default","right"]');
        "two-cols-header": exit JsonArray.TryFromString('["default","left","right","bottom"]');
      end;
      if assigned(aThemeLayouts) and assigned(aThemeLayouts[aLayout]) then
        exit aThemeLayouts[aLayout] as nullable JsonArray;
      if aLayout = "code-run" then
        exit JsonArray.TryFromString('["default","topright","bottomleft","output"]');
    end;

    class method IsBuiltin(aLayout: not nullable String): Boolean;
    begin
      exit aLayout in ["default", "cover", "section", "center", "end", "two-cols", "two-cols-header"];
    end;

    class method ValidateLayouts(aLayouts: nullable JsonNode);
    begin
      if not (aLayouts is JsonObject) then
        raise new Exception("Theme layouts must map layout names to arrays of slot names.");
      var lLayouts := aLayouts as JsonObject;
      for each lName in lLayouts.Keys do begin
        if not fName.IsMatch(lName) or IsBuiltin(lName) or not (lLayouts[lName] is JsonArray) then
          raise new Exception("Invalid custom layout: " + lName);
        var lSeen := new HashSet<String>;
        for each lSlot in lLayouts[lName] as JsonArray do begin
          if (lSlot.NodeKind <> JsonNodeKind.String) or not fName.IsMatch(lSlot.StringValue) or not lSeen.Add(lSlot.StringValue) then
            raise new Exception("Invalid or repeated slot in layout: " + lName);
        end;
      end;
    end;

    method IncludeCode(aLine: not nullable String; aDiagnostics: not nullable JsonArray; out aFailed: Boolean): not nullable String;
    begin
      aFailed := false;
      try
        var lEntry := fInclude.Match(aLine);
        if not assigned(lEntry) then
          raise new Exception("Expected a local file path after <<<.");
        var lReference := coalesce(lEntry.Groups[1], lEntry.Groups[2], lEntry.Groups[3]) as not nullable;
        var lAtRoot := lReference.StartsWith("@/");
        var lRelative := if lAtRoot then lReference.Substring(2) else lReference;
        var lPath := SlideFiles.Resolve(fRoot, fFolder, lRelative);
        if not assigned(lPath) and lAtRoot and (fFolder <> fRoot) then
          lPath := SlideFiles.Resolve(fRoot, fRoot, lRelative);
        if not assigned(lPath) then
          raise new Exception("Code file is missing or outside the workspace: " + lReference);

        var lInfo := (lEntry.Groups[4] as not nullable).Trim.Replace(#9, ' ') as not nullable;
        var lLanguage := ExtensionLanguage(lPath);
        if (length(lInfo) > 0) and not lInfo.StartsWith("{") then begin
          var lToken := lInfo.Split(' ')[0];
          if not fLanguage.IsMatch(lToken) then
            raise new Exception("Invalid snippet language: " + lToken);
          lLanguage := lToken.ToLowerInvariant;
          lInfo := lInfo.Substring(length(lToken)).Trim as not nullable;
        end;
        var lRanges := "";
        var lUnsupported := false;
        while length(lInfo) > 0 do begin
          var lOption := fIncludeOption.Match(lInfo);
          if not assigned(lOption) then begin
            lUnsupported := true;
            break;
          end;
          var lValue := lOption.Groups[1] as not nullable;
          if fHighlight.IsMatch(lValue) and (length(lRanges) = 0) then
            lRanges := " {" + lValue + "}"
          else
            lUnsupported := true;
          lInfo := lOption.Groups[2] as not nullable;
        end;
        if lUnsupported then
          aDiagnostics.Add("Unsupported editor options on " + lReference + ". Showing highlighted code.");

        var lSource := fSources[lPath];
        if not assigned(lSource) then begin
          if new File(lPath).Size > 524288 then
            raise new Exception("Code snippet exceeds 512 KB: " + lReference);
          lSource := File.ReadText(lPath, Encoding.UTF8);
          if not assigned(lSource) or lSource.Contains(#0) then
            raise new Exception("Expected a UTF-8 code file: " + lReference);
          fSources[lPath] := lSource;
          fRevisions.Append(SlideFiles.Revision(lPath)).Append(SlideFiles.Revision(lSource));
        end;

        var lEscaped := lSource.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;");
        exit '<pre><code class="language-' + lLanguage + lRanges + '">' + lEscaped + '</code></pre>';
      except
        on E: Exception do begin
          aFailed := true;
          aDiagnostics.Add(E.Message);
          exit '<p class="slide-include-error">Code snippet unavailable.</p>';
        end;
      end;
    end;

  private

    class method ExtensionLanguage(aPath: not nullable String): not nullable String;
    begin
      var lExtension := aPath.PathExtension.ToLowerInvariant.TrimStart('.') as not nullable;
      case lExtension of
        "pas", "oxygene", "dpr": exit "pascal";
        "py": exit "python";
        "js", "mjs": exit "javascript";
        "ts": exit "typescript";
        "cs": exit "csharp";
        "sh": exit "bash";
      end;
      exit if fLanguage.IsMatch(lExtension) then lExtension else "text";
    end;

  end;

end.
