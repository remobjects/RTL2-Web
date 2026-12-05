namespace RemObjects.Elements.Slides;

uses
  RemObjects.Elements.RTL.Markdown,
  RemObjects.InternetPack,
  RemObjects.InternetPack.Http;

type
  SlidePreview = public class
  assembly
    property ID: not nullable String; readonly;
    property Root: not nullable String; readonly;
    property State := new JsonObject;
    constructor(aRoot: not nullable String; aPath: not nullable String; aOrigin: not nullable String);
    begin
      Root := aRoot;
      Path := aPath;
      ID := Guid.NewGuid.ToString as not nullable String;
      URL := aOrigin + "/d/" + ID + "/";
    end;
  public
    property Path: not nullable String; readonly;
    property URL: not nullable String; readonly;

    method SetRecordingCountdown(aID: nullable String; aSeconds: Integer);
    begin
      locking self do begin
        State["countdownID"] := aID;
        State["countdown"] := aSeconds;
      end;
    end;

    method CountdownShown(aID: not nullable String): Boolean;
    begin
      locking self do result := State["countdownShown"]:StringValue = aID;
    end;

    method SetSplitLanguages(aLanguages: nullable ImmutableList<String>);
    begin
      var lArray := new JsonArray;
      if assigned(aLanguages) then
        for each lCode in aLanguages do lArray.Add(lCode);
      locking self do begin
        State["split"] := lArray;
        State["splitCaptions"] := new JsonObject;
      end;
    end;

    method SetSplitCaption(aText, aLanguage: not nullable String);
    begin
      locking self do begin
        if not assigned(State["splitCaptions"]) then State["splitCaptions"] := new JsonObject;
        State["splitCaptions"][aLanguage] := aText;
      end;
    end;

    method SetAudienceCaption(aText: not nullable String; aLanguage: nullable String);
    begin
      locking self do begin
        State["caption"] := aText;
        State["captionLanguage"] := aLanguage;
      end;
    end;
  end;

  SlideHost = public class
  private

    field fResources: not nullable String;
    field fBackgrounds: not nullable String;
    field fPort: Integer;
    field fServer: nullable HttpServer;
    field fPreviews := new Dictionary<String, SlidePreview>;
    class field fLanguageTag := Regex.FromPattern("^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8})*$");

    method EnsureStarted;
    begin
      if assigned(fServer) then
        exit;
      var lServer := new HttpServer;
      lServer.BindV4 := true;
      lServer.BindV6 := false;
      var lLoopback := IPAddress.Parse("127.0.0.1");
      lServer.BindAddressV4 := lLoopback;
      lServer.Port := fPort;
      lServer.CloseConnectionsOnShutdown := true;
      lServer.HttpRequest += HandleRequest;
      lServer.Open;
      if lServer.BindingV4.EndPoint.Address.Address <> lLoopback.Address then begin
        lServer.Close;
        raise new Exception("The Slides listener did not bind to IPv4 loopback.");
      end;
      if lServer.Port <= 0 then begin
        lServer.Close;
        raise new Exception("InternetPack did not report the assigned Slides port.");
      end;
      fServer := lServer;
    end;

    class method WriteText(aResponse: not nullable HttpServerResponse; aText: not nullable String;
      aContentType: not nullable String := "text/plain; charset=utf-8"; aCode: Integer := 200);
    begin
      aResponse.HttpCode := HttpStatusCode(aCode);
      aResponse.Header.ContentType := aContentType;
      aResponse.ContentBytes := Encoding.UTF8.GetBytes(aText);
    end;

    class method WriteFile(aResponse: not nullable HttpServerResponse; aPath: not nullable String; aType: not nullable String);
    begin
      aResponse.Header.ContentType := aType;
      aResponse.ContentBytes := File.ReadBytes(aPath);
    end;

    method ReadTranslations(aPreview: not nullable SlidePreview; aPath: not nullable String;
      aDeck: not nullable SlideDeck; aIncludeSplit: Boolean := false; aCurrentLanguage: nullable String := nil): not nullable Dictionary<String, SlideDeck>;
    begin
      result := new Dictionary<String, SlideDeck>;
      if (aDeck.Count = 0) or (aDeck.Diagnostics.Count > 0) then
        exit;
      var lFolder := Path.GetParentDirectory(aPath) as not nullable;
      var lStem := aPath.LastPathComponentWithoutExtension;
      var lEntries := new List<String>(coalesce(aDeck.TranslationLanguages, "").Split(','));
      if DiscoverAudienceEditions then begin
        var lPrefix := lStem + "-";
        for each lSibling in Folder.GetFilesAndFolders(lFolder) do begin
          var lName := lSibling.LastPathComponentWithoutExtension;
          if lSibling.EndsWith(".slides", true) and lName.StartsWith(lPrefix, true) then
            lEntries.Add(lName.Substring(lPrefix.Length));
        end;
      end;
      if assigned(aCurrentLanguage) and (aCurrentLanguage <> "original") then lEntries.Add(aCurrentLanguage);
      if aIncludeSplit then
        for each lCode in aDeck.SplitLanguages do lEntries.Add(lCode);
      for each lEntry in lEntries do begin
        var lLanguage := lEntry.Trim.ToLowerInvariant as not nullable String;
        if result.ContainsKey(lLanguage) or not fLanguageTag.IsMatch(lLanguage) or (lLanguage = aDeck.Language:ToLowerInvariant) then
          continue;
        var lPath := SlideFiles.CanonicalPath(Path.Combine(lFolder, lStem + "-" + lLanguage + aPath.PathExtension));
        if not SlideFiles.IsWithin(aPreview.Root, lPath) or not SlideFiles.DeckExists(lPath) then
          continue;
        try
          var lVariant := new SlideDeck(File.ReadText(SlideFiles.DeckSource(lPath)) as not nullable);
          if lVariant.HasSamePresentationOrder(aDeck) and (lVariant.Diagnostics.Count = 0) then
            result[lLanguage] := lVariant;
        except
          // A companion file can disappear while an editor replaces it.
          on E: Exception do continue;
        end;
      end;
    end;

    class method PaneCaptionLanguage(aCode: not nullable String; aOriginal: not nullable SlideDeck;
      aTranslations: not nullable Dictionary<String, SlideDeck>): nullable String;
    begin
      var lDeck := if aOriginal.Language:Trim:ToLowerInvariant = aCode then aOriginal else aTranslations[aCode];
      var lLanguage := lDeck:Language:Trim:ToLowerInvariant;
      if assigned(lLanguage) and fLanguageTag.IsMatch(lLanguage) then exit lLanguage;
    end;

    method DeckRequest(aRequest: not nullable HttpServerRequest; aResponse: not nullable HttpServerResponse; aPreview: not nullable SlidePreview);
    begin
      var lQuery := aRequest.QueryString;
      if assigned(lQuery) and (lQuery["asset"] = "mermaid") then begin
        WriteText(aResponse, Markdown.MermaidRuntimeJavaScript, "text/javascript; charset=utf-8");
        exit;
      end;
      if assigned(lQuery) and assigned(lQuery["file"]) then begin
        var lFile := SlideFiles.Resolve(aPreview.Root, aPreview.Root, lQuery["file"]);
        var lType := if assigned(lFile) then SlideFiles.ContentType(lFile) else nil;
        if not assigned(lFile) or not assigned(lType) then
          WriteText(aResponse, "Asset not found.", "text/plain; charset=utf-8", 404)
        else begin
          aResponse.Header.SetHeaderValue("Content-Security-Policy", "sandbox; default-src 'none'");
          WriteFile(aResponse, lFile, lType);
        end;
        exit;
      end;
      var lDeckPath := SlideFiles.CanonicalPath(aPreview.Path);
      if not SlideFiles.IsWithin(aPreview.Root, lDeckPath) or not SlideFiles.DeckExists(lDeckPath) then begin
        WriteText(aResponse, "Deck not found.", "text/plain; charset=utf-8", 404);
        exit;
      end;
      var lOriginal := new SlideDeck(File.ReadText(SlideFiles.DeckSource(lDeckPath)) as not nullable);
      var lPane := assigned(lQuery) and (lQuery["pane"] = "1");
      var lPresenter := assigned(lQuery) and (lQuery["presenter"] = "1");
      var lCurrentLanguage: nullable String;
      locking aPreview do lCurrentLanguage := aPreview.State["language"]:StringValue;
      var lTranslations := ReadTranslations(aPreview, lDeckPath, lOriginal, lPane or lPresenter, lCurrentLanguage);
      var lLanguage := if lPresenter then "original" else if assigned(lQuery) then coalesce(lQuery["language"], lCurrentLanguage) else lCurrentLanguage;
      var lDeck := if assigned(lLanguage) then lTranslations[lLanguage] else nil;
      if not assigned(lDeck) then begin
        lDeck := lOriginal;
        lLanguage := "original";
      end;
      var lVariantPath := if lDeck = lOriginal then lDeckPath else Path.ChangeExtension(lDeckPath, nil) + "-" + lLanguage + lDeckPath.PathExtension;
      var lRendered := lDeck.Render(aPreview.Root, SlideFiles.DeckFolder(lVariantPath), lPresenter, nil,
        lOriginal.StyleReference, SlideFiles.DeckFolder(lDeckPath));
      if lPane and assigned(lQuery["language"]) then
        lRendered["captionLanguage"] := PaneCaptionLanguage(lQuery["language"], lOriginal, lTranslations);
      if lPresenter or DiscoverAudienceEditions or assigned(lOriginal.TranslationLanguages) or lPane or (lLanguage <> "original") then begin
        var lRevision := new StringBuilder;
        lRevision.Append(lRendered["revision"].StringValue).Append(lOriginal.Revision).Append(lLanguage);
        var lLanguages := new JsonArray;
        var lDeclared := coalesce(lOriginal.TranslationLanguages, "").ToLowerInvariant.Split(',').Select(t -> t.Trim).ToList;
        for each lTag in lTranslations.Keys.OrderBy(aTag -> aTag) do begin
          if DiscoverAudienceEditions or not lPresenter or lDeclared.Contains(lTag) or (lTag = lCurrentLanguage) then lLanguages.Add(lTag);
          lRevision.Append(lTag).Append(lTranslations[lTag].Revision);
        end;
        lRendered["language"] := lLanguage as not nullable;
        if lPresenter then begin
          var lGrid := new JsonArray;
          var lSource := lOriginal.Language:Trim:ToLowerInvariant;
          for each lTag in lOriginal.AudienceGridLanguages do
            if (lTag = lSource) or lTranslations.ContainsKey(lTag) then lGrid.Add(lTag);
          lRendered["gridLanguages"] := lGrid;
          var lCaptions := assigned(OpenCaptionControls);
          lRendered["hasCaptionControls"] := lCaptions;
          lRevision.Append(if lCaptions then "captions-on" else "captions-off");
          lRevision.Append(lLanguages.ToJsonString);
          lRendered["languages"] := lLanguages;
          lRendered["sourceLanguage"] := coalesce(lOriginal.Language, "") as not nullable;
        end;
        lRendered["revision"] := SlideFiles.Revision(lRevision.ToString as not nullable);
      end;
      if assigned(lQuery) and (lQuery["revision"] = "1") then
        WriteText(aResponse, lRendered["revision"].StringValue as not nullable)
      else
        WriteText(aResponse, lRendered.ToJsonString, "application/json; charset=utf-8");
    end;

    method StateRequest(aRequest: not nullable HttpServerRequest; aResponse: not nullable HttpServerResponse;
      aPreview: not nullable SlidePreview; aAuthority: not nullable String);
    begin
      locking aPreview do begin
        if aRequest.Header.RequestType = "POST" then begin
          if aRequest.Header.GetHeaderValue("Origin") <> "http://" + aAuthority then begin
            WriteText(aResponse, "Invalid source.", "text/plain; charset=utf-8", 403);
            exit;
          end;
          var lQuery := aRequest.QueryString;
          if not assigned(lQuery) then begin
            WriteText(aResponse, "Missing presentation state.", "text/plain; charset=utf-8", 400);
            exit;
          end;
          if assigned(lQuery["countdownShown"]) then begin
            if lQuery["countdownShown"] = aPreview.State["countdownID"]:StringValue then
              aPreview.State["countdownShown"] := lQuery["countdownShown"];
            WriteText(aResponse, "");
            exit;
          end;
          if lQuery["captions"] = "open" then begin
            var lOpen := OpenCaptionControls;
            if assigned(lOpen) then begin
              lOpen(aPreview.Root, aPreview.Path);
              WriteText(aResponse, "");
            end
            else WriteText(aResponse, "Caption controls are unavailable.", "text/plain; charset=utf-8", 404);
            exit;
          end;
          var lLanguage := lQuery["language"];
          var lVersion := coalesce(aPreview.State["version"]:IntegerValue, 0) + 1;
          if assigned(lLanguage) then begin
            if lLanguage <> "original" then begin
              var lPath := SlideFiles.CanonicalPath(aPreview.Path);
              if not SlideFiles.IsWithin(aPreview.Root, lPath) or not SlideFiles.DeckExists(lPath) then begin
                WriteText(aResponse, "Deck not found.", "text/plain; charset=utf-8", 404);
                exit;
              end;
              var lOriginal := new SlideDeck(File.ReadText(SlideFiles.DeckSource(lPath)) as not nullable);
              if not ReadTranslations(aPreview, lPath, lOriginal, false, aPreview.State["language"]:StringValue).ContainsKey(lLanguage) then begin
                WriteText(aResponse, "Translation unavailable.", "text/plain; charset=utf-8", 400);
                exit;
              end;
            end;
            aPreview.State["language"] := lLanguage;
          end
          else if assigned(lQuery["chartMode"]) then begin
            var lSlide := Convert.TryToInt32(lQuery["slide"]);
            var lMode := Convert.TryToInt32(lQuery["chartMode"]);
            if not assigned(lSlide) or (lSlide < 1) or not assigned(lMode) or (lMode < 0) or (lMode > 3) then begin
              WriteText(aResponse, "Invalid chart mode.", "text/plain; charset=utf-8", 400);
              exit;
            end;
            if not assigned(aPreview.State["chartModes"]) then
              aPreview.State["chartModes"] := new JsonObject;
            (aPreview.State["chartModes"] as JsonObject)[lSlide.ToString] := lMode as not nullable;
          end
          else begin
            var lSlide := Convert.TryToInt32(lQuery["slide"]);
            var lStep := Convert.TryToInt32(lQuery["step"]);
            if not assigned(lSlide) or not assigned(lStep) or (lSlide < 1) or (lStep < 0) then begin
              WriteText(aResponse, "Invalid slide position.", "text/plain; charset=utf-8", 400);
              exit;
            end;
            aPreview.State["slide"] := lSlide as not nullable;
            aPreview.State["step"] := lStep as not nullable;
            aPreview.State["positionVersion"] := lVersion;
          end;
          aPreview.State["version"] := lVersion;
        end
        else if aRequest.Header.RequestType <> "GET" then begin
          WriteText(aResponse, "Method not allowed.", "text/plain; charset=utf-8", 405);
          exit;
        end;
        WriteText(aResponse, aPreview.State.ToJsonString, "application/json; charset=utf-8");
      end;
    end;

    method HandleRequest(aSender: Object; aEvent: HttpRequestEventArgs);
    begin
      var lResponse := aEvent.Response as not nullable;
      var lRequest := aEvent.Request as not nullable;
      lResponse.Header.SetHeaderValue("Cache-Control", "no-store");
      lResponse.Header.SetHeaderValue("X-Content-Type-Options", "nosniff");
      lResponse.Header.SetHeaderValue("Referrer-Policy", "no-referrer");
      var lAuthority := lRequest.Header.GetHeaderValue("Host");
      var lPort := Port.ToString;
      if not (lAuthority in ["127.0.0.1:" + lPort, "localhost:" + lPort]) then begin
        WriteText(lResponse, "Invalid host.", "text/plain; charset=utf-8", 403);
        exit;
      end;

      var lParts := lRequest.Path.Split('/');
      var lPreview: nullable SlidePreview;
      if (length(lParts) >= 4) and (lParts[1] = "d") then
        locking self do
          lPreview := fPreviews[lParts[2]];
      if not assigned(lPreview) then begin
        WriteText(lResponse, "Preview not found.", "text/plain; charset=utf-8", 404);
        exit;
      end;

      try
        var lRoute := lParts.Skip(3).JoinedString("/") as not nullable;
        if lRoute = "state" then begin
          StateRequest(lRequest, lResponse, lPreview, lAuthority as not nullable);
          exit;
        end;
        if lRequest.Header.RequestType <> "GET" then begin
          WriteText(lResponse, "Method not allowed.", "text/plain; charset=utf-8", 405);
          exit;
        end;
        case lRoute of
          "": WriteFile(lResponse, Path.Combine(fResources, "presenter.html"), "text/html; charset=utf-8");
          "deck": DeckRequest(lRequest, lResponse, lPreview);
          "slides.js", "highlight.pack.js": WriteFile(lResponse, Path.Combine(fResources, lRoute), "text/javascript; charset=utf-8");
          "slides.css", "highlight-vs.css": WriteFile(lResponse, Path.Combine(fResources, lRoute), "text/css; charset=utf-8");
          "assets/background-light.png", "assets/background-dark.png":
            WriteFile(lResponse, Path.Combine(fBackgrounds, lParts[4]), "image/png");
          else WriteText(lResponse, "Resource not found.", "text/plain; charset=utf-8", 404);
        end;
      except
        on E: Exception do WriteText(lResponse, "Could not load the slide resource.", "text/plain; charset=utf-8", 500);
      end;
    end;

  public

    constructor(aResources: not nullable String; aBackgrounds: not nullable String; aPort: Integer := 0);
    begin
      fResources := aResources;
      fBackgrounds := aBackgrounds;
      fPort := aPort;
    end;

    property DiscoverAudienceEditions: Boolean;
    property OpenCaptionControls: nullable block(aRoot: not nullable String; aPath: not nullable String);
    property Port: Integer read coalesce(fServer:Port, 0);

    method ExportAudienceHtml(aRoot: not nullable String; aPath: not nullable String): not nullable String;
    begin
      exit ExportAudienceHtml(aRoot, aPath, nil);
    end;

    method ExportAudienceHtml(aRoot: not nullable String; aPath: not nullable String; aFallbackStyle: nullable String): not nullable String;
    begin
      exit ExportAudienceHtml(aRoot, aPath, aFallbackStyle, nil);
    end;

    method ExportAudienceHtml(aRoot, aPath: not nullable String; aFallbackStyle: nullable String;
      aSnapshotAsset: nullable SlideAssetEncoder): not nullable String;
    begin
      exit ExportAudienceHtml(aRoot, aPath, aFallbackStyle, aSnapshotAsset, SlideFiles.DeckFolder(aPath));
    end;

    method ExportAudienceHtml(aRoot, aPath: not nullable String; aFallbackStyle: nullable String;
      aSnapshotAsset: nullable SlideAssetEncoder; aFallbackFolder: not nullable String): not nullable String;
    begin
      exit AudienceHtml(aRoot, aPath, aFallbackStyle, aSnapshotAsset, aFallbackFolder, 0);
    end;

    method PreviewAudienceHtml(aRoot, aPath: not nullable String; aSlide: Integer; aAssetsFolder: not nullable String): not nullable String;
    begin
      if aSlide < 1 then raise new Exception("Slide number is outside this deck.");
      exit AudienceHtml(aRoot, aPath, nil, AssetFiles(aAssetsFolder, ""), SlideFiles.DeckFolder(aPath), aSlide);
    end;

    method WriteAudienceHtml(aRoot, aPath, aDestination: not nullable String);
    begin
      // Publish the HTML only after its companion files are complete.
      var lName := "slide-assets-" + Guid.NewGuid.ToString;
      var lFolder := Path.Combine(Path.GetParentDirectory(aDestination), lName);
      Folder.Create(lFolder);
      try
        var lHtml := ExportAudienceHtml(aRoot, aPath, nil, AssetFiles(lFolder, lName + "/"));
        SlideFiles.WriteAtomically(aDestination, lHtml);
      except
        Folder.Delete(lFolder);
        raise;
      end;
    end;

    class method AssetFiles(aAssetsFolder, aPrefix: not nullable String): not nullable SlideAssetEncoder; private;
    begin
      var lFiles := new Dictionary<String, String>;
      exit (aFile, aType) -> begin
        if not lFiles.ContainsKey(aFile) then begin
          var lName := lFiles.Count.ToString + Path.GetExtension(aFile);
          File.CopyTo(aFile, Path.Combine(aAssetsFolder, lName));
          lFiles[aFile] := lName;
        end;
        exit aPrefix + lFiles[aFile];
      end;
    end;

    method AudienceHtml(aRoot, aPath: not nullable String; aFallbackStyle: nullable String;
      aSnapshotAsset: nullable SlideAssetEncoder; aFallbackFolder: not nullable String; aSlide: Integer): not nullable String; private;
    begin
      var lRoot := SlideFiles.CanonicalPath(aRoot);
      var lPath := SlideFiles.CanonicalPath(aPath);
      if not SlideFiles.IsWithin(lRoot, lPath) or not SlideFiles.DeckExists(lPath) then
        raise new Exception("Deck is missing or outside the workspace.");

      var lDeck := new SlideDeck(File.ReadText(SlideFiles.DeckSource(lPath)) as not nullable);
      if (lDeck.Count = 0) or (lDeck.Diagnostics.Count > 0) then
        raise new Exception("The deck must contain at least one slide and have balanced code fences and comments.");
      var lEncode: SlideAssetEncoder := (aFile, aType) -> Url.UrlWithFilePath(aFile).ToAbsoluteString as not nullable;
      if assigned(aSnapshotAsset) then
        lEncode := aSnapshotAsset;
      var lData := lDeck.Render(lRoot, SlideFiles.DeckFolder(lPath), false, lEncode, aFallbackStyle, aFallbackFolder, aSlide);
      if assigned(lData["styleError"]) then
        raise new Exception(lData["styleError"].StringValue);
      if (lData["slides"] as JsonArray).Count = 0 then
        raise new Exception("The deck has no visible slides to export.");
      for each lSlide in lData["slides"] as JsonArray index i do
        if lSlide["includeError"]:BooleanValue = true then
          raise new Exception("Could not export slide " + (i + 1).ToString + ": a code snippet is unavailable.");

      var lNonce := Guid.NewGuid.ToString as not nullable String;
      var lTemplate := File.ReadText(Path.Combine(fResources, "presenter.html")) as not nullable;
      var lStyle := File.ReadText(Path.Combine(fResources, "slides.css")) as not nullable;
      for each lName in ["background-light.png", "background-dark.png"] do
        lStyle := lStyle.Replace('url("assets/' + lName + '")', 'url("' + lEncode(Path.Combine(fBackgrounds, lName), "image/png") + '")');

      var lPayload := lData.ToJsonString.Replace("<", "\u003c");
      var lScripts := '<script type="application/json" id="exported-deck">' + lPayload + '</script>'
        + ExportScript(File.ReadText(Path.Combine(fResources, "highlight.pack.js")) as not nullable, lNonce);
      if lPayload.Contains("elements-markdown-mermaid") then
        lScripts := lScripts + ExportScript(Markdown.MermaidRuntimeJavaScript, lNonce);
      lScripts := lScripts + ExportScript(File.ReadText(Path.Combine(fResources, "slides.js")) as not nullable, lNonce);

      var lPolicySources := 'default-src ''none''; base-uri ''none''; style-src ''unsafe-inline''; img-src ''self'' file: https: http:; media-src ''self'' file: https: http:; font-src ''self'' file:;';
      var lPolicy := '<meta http-equiv="Content-Security-Policy" content="' + lPolicySources + ' script-src ''nonce-' + lNonce + '''">';
      result := lTemplate.Replace("<head>", "<head>" + lPolicy)
        .Replace('<link rel="stylesheet" href="https://use.typekit.net/nbz6fkz.css">', '')
        .Replace('<link rel="stylesheet" href="highlight-vs.css">', '<style>' +
          File.ReadText(Path.Combine(fResources, "highlight-vs.css")) + '</style>')
        .Replace('<link rel="stylesheet" href="slides.css">', '<style>' + lStyle + '</style>')
        .Replace('<script src="highlight.pack.js"></script>', '')
        .Replace('<script type="module" src="slides.js"></script>', '')
        .Replace("</body>", lScripts + #10 + "</body>");
    end;

    class method ExportScript(aScript: not nullable String; aNonce: not nullable String): not nullable String; private;
    begin
      var lData := Convert.ToBase64String(Encoding.UTF8.GetBytes(aScript));
      // Transport source as data so script text cannot terminate the HTML tag.
      result := '<script nonce="' + aNonce + '">(()=>{const s=document.createElement("script");s.nonce=document.currentScript.nonce;'
        + 's.textContent=new TextDecoder().decode(Uint8Array.from(atob("' + lData
        + '"),c=>c.charCodeAt(0)));document.head.append(s);})();</script>';
    end;

    method SplitCaptionLanguages(aPreview: not nullable SlidePreview; aDeck: not nullable SlideDeck): not nullable List<String>;
    begin
      result := new List<String>;
      var lPath := SlideFiles.CanonicalPath(aPreview.Path);
      if not SlideFiles.IsWithin(aPreview.Root, lPath) then exit;
      var lTranslations := ReadTranslations(aPreview, lPath, aDeck, true);
      for each lCode in aDeck.SplitLanguages do begin
        var lLanguage := PaneCaptionLanguage(lCode, aDeck, lTranslations);
        if assigned(lLanguage) and not result.Contains(lLanguage) then result.Add(lLanguage);
      end;
    end;

    method OpenDeck(aRoot: not nullable String; aPath: not nullable String): not nullable SlidePreview;
    begin
      var lRoot := SlideFiles.CanonicalPath(aRoot);
      var lPath := SlideFiles.CanonicalPath(aPath);
      if not SlideFiles.IsWithin(lRoot, lPath) or not SlideFiles.DeckExists(lPath) then
        raise new Exception("Deck is missing or outside the workspace.");
      locking self do begin
        for each lEntry in fPreviews do begin
          if (lEntry.Value.Root = lRoot) and (lEntry.Value.Path = lPath) then
            exit lEntry.Value;
        end;
        EnsureStarted;
        result := new SlidePreview(lRoot, lPath, "http://127.0.0.1:" + Port.ToString);
        fPreviews[result.ID] := result;
      end;
    end;

    method ListPreviews(aRoot: not nullable String): not nullable JsonArray;
    begin
      var lRoot := SlideFiles.CanonicalPath(aRoot);
      result := new JsonArray;
      locking self do begin
        for each lEntry in fPreviews do begin
          if lEntry.Value.Root = lRoot then begin
            var lValue := new JsonObject;
            lValue["path"] := lEntry.Value.Path;
            lValue["url"] := lEntry.Value.URL;
            result.Add(lValue);
          end;
        end;
      end;
    end;

    method CloseDeck(aRoot: not nullable String; aPath: not nullable String): Boolean;
    begin
      var lRoot := SlideFiles.CanonicalPath(aRoot);
      var lPath := SlideFiles.CanonicalPath(aPath);
      locking self do begin
        var lID: nullable String;
        for each lEntry in fPreviews do begin
          if (lEntry.Value.Root = lRoot) and (lEntry.Value.Path = lPath) then begin
            lID := lEntry.Key;
            break;
          end;
        end;
        if assigned(lID) then begin
          fPreviews.Remove(lID);
          exit true;
        end;
      end;
    end;

    method IsAudienceURL(aURL: nullable String): Boolean;
    begin
      if not assigned(aURL) then
        exit;
      locking self do begin
        for each lEntry in fPreviews do begin
          var lPrefix := lEntry.Value.URL + "?presentation=1";
          if (aURL = lPrefix) or aURL.StartsWith(lPrefix + "#") then
            exit true;
        end;
      end;
    end;

    method Stop;
    begin
      var lServer: nullable HttpServer;
      locking self do begin
        lServer := fServer;
        fServer := nil;
        fPreviews.RemoveAll;
      end;
      lServer:Close;
    end;

  end;

end.
