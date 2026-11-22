namespace RemObjects.Elements.Slides;

type
  SlideTheme = public class
  private

    class field fCssToken := Regex.FromPattern('(/\*[^*]*\*+(?:[^/*][^*]*\*+)*/)|("[^"]*"|''[^'']*'')|(url\(\s*(?:"([^"]*)"|''([^'']*)''|([^\s()]+))\s*\))');
    class field fUnsupportedCss := Regex.FromPattern('@import|(?:image-set|src|image)\(');
    field fAssets := new Dictionary<String, String>;
    field fPackage: not nullable String;
    field fRoot: not nullable String;
    field fEncode: nullable SlideAssetEncoder;

    method EncodeAsset(aFile: not nullable String; aType: not nullable String): not nullable String;
    begin
      var lKey := fAssets[aFile];
      if not assigned(lKey) then begin
        lKey := SlideFiles.RevisionBytes(File.ReadBytes(aFile));
        fAssets[aFile] := lKey;
      end;
      if assigned(fEncode) then
        exit fEncode(aFile, aType);
      exit SlideFiles.AssetUrl(fRoot, aFile) + "&v=" + lKey;
    end;

    method RewriteCss(aText: not nullable String; aFolder: not nullable String): not nullable String;
    begin
      if aText.Contains("\") or (length(aText) > 262144) then
        raise new Exception("Theme CSS must be at most 256 KB and cannot use CSS escapes.");
      var lOutput := new StringBuilder;
      var lPosition := 0;
      var lRules := new StringBuilder;
      for each lMatch in fCssToken.Matches(aText) do begin
        var lBefore := aText.Substring(lPosition, lMatch.Index - lPosition);
        lOutput.Append(lBefore);
        lRules.Append(lBefore);
        lPosition := lMatch.Index + length(lMatch.Value);
        if assigned(lMatch.Groups[1]) then
          continue;
        if assigned(lMatch.Groups[2]) then begin
          lOutput.Append(lMatch.Value);
          lRules.Append(" ");
          continue;
        end;
        var lReference := coalesce(lMatch.Groups[4], lMatch.Groups[5], lMatch.Groups[6]);
        var lFile := SlideFiles.Resolve(fPackage, aFolder, lReference);
        var lType := if assigned(lFile) then SlideFiles.ContentType(lFile) else nil;
        if not assigned(lFile) or not assigned(lType) then
          raise new Exception("Missing or unsupported theme asset: " + lReference);
        lOutput.Append('url("').Append(EncodeAsset(lFile, lType)).Append('")');
        lRules.Append(" ");
      end;
      var lTail := aText.Substring(lPosition);
      lOutput.Append(lTail);
      lRules.Append(lTail);
      var lRuleText := (lRules.ToString as String).ToLowerInvariant as not nullable;
      if fUnsupportedCss.IsMatch(lRuleText) or lRuleText.Contains("url(") then
        raise new Exception("Theme CSS supports package assets via url() and does not support imports.");
      exit lOutput.ToString as not nullable;
    end;

  public

    const Extension = ".slides-theme";

    property Manifest: not nullable JsonObject; readonly;
    property Source: not nullable String; readonly;
    property StylesheetPath: nullable String; readonly;
    property CssSource: nullable String; readonly;
    property Css: nullable String; readonly;
    property Revision: not nullable String; readonly;

    constructor(aRoot: not nullable String; aPackage: not nullable String; aEncode: nullable SlideAssetEncoder := nil;
      aManifest: nullable String := nil; aCss: nullable String := nil);
    begin
      fRoot := aRoot;
      fPackage := SlideFiles.CanonicalPath(aPackage);
      fEncode := aEncode;
      if not SlideFiles.IsWithin(aRoot, fPackage) or not fPackage.EndsWith(Extension, true) then
        raise new Exception("The theme package must be inside the workspace.");
      var lManifest := SlideFiles.Resolve(fPackage, fPackage, "theme.json");
      if not assigned(aManifest) and not assigned(lManifest) then
        raise new Exception("The theme package requires theme.json.");
      Source := coalesce(aManifest, File.ReadText(lManifest)) as not nullable;
      Manifest := SlideDeck.ParseStyle(Source, true);
      var lStylesheet := Manifest["stylesheet"]:StringValue;
      if assigned(lStylesheet) then begin
        StylesheetPath := SlideFiles.Resolve(fPackage, fPackage, lStylesheet);
        if assigned(aCss) and not assigned(StylesheetPath) and (lStylesheet = "theme.css") then
          StylesheetPath := Path.Combine(fPackage, "theme.css");
        if not assigned(StylesheetPath) or not StylesheetPath.EndsWith(".css", true)
          or not SlideFiles.IsWithin(fPackage, SlideFiles.CanonicalPath(StylesheetPath)) then
          raise new Exception("The stylesheet must be a CSS file inside the theme package.");
        CssSource := coalesce(aCss, File.ReadText(StylesheetPath));
        Css := RewriteCss(CssSource as not nullable, Path.GetParentDirectory(StylesheetPath) as not nullable);
      end
      else if assigned(aCss) then
        raise new Exception("Declare the stylesheet in theme.json before supplying CSS.");

      for each lVariant in ["light", "dark"] do
        for each lKey in ["background", "logo"] do
          Asset(Manifest[lVariant]:Item[lKey]:StringValue);

      var lRevision := new StringBuilder;
      lRevision.Append(SlideFiles.Revision(Source));
      if assigned(CssSource) then
        lRevision.Append(SlideFiles.Revision(CssSource));
      for each lFile in fAssets.Keys.OrderBy(aPath -> aPath) do
        lRevision.Append(fAssets[lFile]);
      Revision := SlideFiles.Revision(lRevision.ToString as not nullable);
    end;

    method Asset(aReference: nullable String): nullable String;
    begin
      if not assigned(aReference) or (aReference = "false") then
        exit;
      var lFile := SlideFiles.Resolve(fPackage, fPackage, aReference);
      var lType := if assigned(lFile) then SlideFiles.ContentType(lFile) else nil;
      if not assigned(lFile) or not assigned(lType) or not lType.StartsWith("image/") then
        raise new Exception("Missing or unsupported theme image: " + aReference);
      exit EncodeAsset(lFile, lType);
    end;

  end;

end.
