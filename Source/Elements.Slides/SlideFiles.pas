namespace RemObjects.Elements.Slides;

[System.Runtime.InteropServices.DllImport('/usr/lib/system/libcommonCrypto.dylib')]
method CC_SHA256(aBytes: array of Byte; aLength: UInt32; aDigest: array of Byte): IntPtr; external;

[System.Runtime.InteropServices.DllImport('/usr/lib/libSystem.B.dylib')]
method renamex_np(aOld, aNew: ^AnsiChar; aFlags: UInt32): Integer; external;

type
  SlideDocumentWrite = assembly block;
  SlideAssetEncoder = public block(aPath: not nullable String; aType: not nullable String): not nullable String;

  SlideFiles = public static class
  public

    class method CanonicalPath(aPath: not nullable String): not nullable String;
    begin
      var lPath := Path.GetFullPath(aPath) as not nullable String;
      var lMissing := new Stack<String>;
      while not File.Exists(lPath) and not Folder.Exists(lPath) do begin
        var lParent := Path.GetParentDirectory(lPath);
        if not assigned(lParent) or (lParent = lPath) then
          raise new Exception("Could not resolve slide path: " + aPath);
        lMissing.Push(lPath.LastPathComponent as not nullable);
        lPath := lParent;
      end;
      // Resolve an existing ancestor first so missing files use the same
      // spelling as the workspace, including macOS aliases such as /tmp.
      lPath := (lPath as NSString).stringByResolvingSymlinksInPath as not nullable String;
      while lMissing.Count > 0 do
        lPath := Path.Combine(lPath, lMissing.Pop);
      exit lPath;
    end;

    class method IsWithin(aRoot: not nullable String; aPath: not nullable String): Boolean;
    begin
      exit aPath.StartsWith(aRoot.TrimEnd('/') + "/");
    end;

    // The public document URL stays the same for a Markdown file and a package.
    class method DeckSource(aPath: not nullable String): not nullable String;
    begin
      if not aPath.EndsWith(".slides", true) or not Folder.Exists(aPath) then exit aPath;
      var lSource := Path.Combine(aPath, "slides.md");
      if not File.Exists(lSource) or (CanonicalPath(lSource) <> Path.Combine(CanonicalPath(aPath), "slides.md")) then
        raise new Exception("The Slides package must contain a regular slides.md file.");
      exit lSource as not nullable;
    end;

    class method DeckExists(aPath: not nullable String): Boolean;
    begin
      if not aPath.EndsWith(".slides", true) then exit false;
      try
        exit File.Exists(DeckSource(aPath));
      except
        on E: Exception do exit false;
      end;
    end;

    class method DeckFolder(aPath: not nullable String): not nullable String;
    begin
      exit Path.GetParentDirectory(DeckSource(aPath)) as not nullable;
    end;

    class method EnsureDeckBundle(aPath: not nullable String);
    begin
      var lPath := CanonicalPath(aPath);
      if not lPath.EndsWith(".slides", true) then raise new Exception("Expected a .slides document.");
      if Folder.Exists(lPath) then begin
        DeckSource(lPath);
        exit;
      end;
      CoordinateWrite(lPath, NSFileCoordinatorWritingOptions.ForReplacing, () -> begin
        if not DeckExists(lPath) then raise new Exception("The Slides document is missing or invalid.");
        if Folder.Exists(lPath) then exit;
        var lStage := Path.Combine(Path.GetParentDirectory(lPath), ".slides-package-" + Guid.NewGuid.ToString);
        Folder.Create(lStage);
        try
          var lManager := NSFileManager.defaultManager;
          var lIOError: NSError := nil;
          var lLegacy := Path.ChangeExtension(lPath, nil) + ".slides-performance";
          if Folder.Exists(lLegacy) then begin
            if (CanonicalPath(lLegacy) <> lLegacy) or not lManager.copyItemAtPath(lLegacy)
                toPath(Path.Combine(lStage, "performance")) error(var lIOError) then
              raise new Exception("Could not copy the existing narration into the package.");
          end;
          // Link the original inode so the conversion preserves encoding, metadata and in-place writes.
          if not lManager.linkItemAtPath(lPath) toPath(Path.Combine(lStage, "slides.md")) error(var lIOError) then
            raise new Exception(lIOError.localizedDescription);
          // RENAME_SWAP publishes the complete directory and retains the original file until success.
          if renamex_np(NSString(lStage).fileSystemRepresentation, NSString(lPath).fileSystemRepresentation, 2) <> 0 then
            raise new Exception("The filesystem could not exchange the Slides file and its prepared package.");
        finally
          NSFileManager.defaultManager.removeItemAtPath(lStage) error(nil);
        end;
      end);
    end;

    // Serialize edits and package conversion using the same public document URL.
    class method TryWriteSource(aPath, aExpected, aText: not nullable String): Boolean;
    begin
      var lSaved := false;
      CoordinateWrite(aPath, NSFileCoordinatorWritingOptions(0), () -> begin
        if CanonicalPath(aPath) <> aPath then raise new Exception("The document path changed.");
        var lSource := DeckSource(aPath);
        var lCurrent := File.ReadText(lSource);
        if lCurrent = aExpected then begin
          WriteAtomically(lSource, aText);
          lSaved := true;
        end
        else lSaved := lCurrent = aText;
      end);
      exit lSaved;
    end;

    class method CoordinateWrite(aPath: not nullable String; aOptions: NSFileCoordinatorWritingOptions; aAction: not nullable SlideDocumentWrite); private;
    begin
      var lCoordinator := new NSFileCoordinator withFilePresenter(nil);
      var lError: NSError := nil;
      var lFailure: nullable String;
      lCoordinator.coordinateWritingItemAtURL(NSURL.fileURLWithPath(aPath)) options(aOptions)
        error(var lError) byAccessor(lUrl -> begin
          try
            aAction();
          except
            on E: Exception do lFailure := E.Message;
          end;
        end);
      if assigned(lError) or assigned(lFailure) then
        raise new Exception(coalesce(lFailure, lError:localizedDescription as String));
    end;

    class method ResourcePath(aFolder, aRelative: not nullable String): not nullable String;
    begin
      var lPath := CanonicalPath(Path.Combine(aFolder, aRelative));
      if aFolder.EndsWith(".slides", true) and not File.Exists(lPath) and not Folder.Exists(lPath) then
        exit CanonicalPath(Path.Combine(Path.GetParentDirectory(aFolder), aRelative));
      exit lPath;
    end;

    class method Resolve(aRoot: not nullable String; aFolder: not nullable String; aRelative: nullable String): nullable String;
    begin
      if not assigned(aRelative) or (length(aRelative) = 0) or aRelative.StartsWith("/")
        or aRelative.Contains(":") or aRelative.Contains("\") or aRelative.Contains(#0) then
        exit;
      var lPath := ResourcePath(aFolder, aRelative);
      if IsWithin(aRoot, lPath) and File.Exists(lPath) then
        exit lPath;
    end;

    class method ContentType(aPath: not nullable String): nullable String;
    begin
      case aPath.PathExtension.ToLower.TrimStart('.') of
        "png": exit "image/png";
        "jpg", "jpeg": exit "image/jpeg";
        "gif": exit "image/gif";
        "svg": exit "image/svg+xml";
        "webp": exit "image/webp";
        "avif": exit "image/avif";
        "mp3": exit "audio/mpeg";
        "wav": exit "audio/wav";
        "mp4": exit "video/mp4";
        "webm": exit "video/webm";
        "woff2": exit "font/woff2";
        "woff": exit "font/woff";
      end;
    end;

    class method ImageUrl(aRoot: not nullable String; aFolder: not nullable String; aValue: nullable String;
      aEncodeAsset: nullable SlideAssetEncoder := nil): nullable String;
    begin
      if not assigned(aValue) or (aValue = "false") then
        exit;
      if aValue.StartsWith("https://") or aValue.StartsWith("http://") then
        exit aValue;
      var lUnescaped := coalesce(Url.TryRemovePercentEncodingsFromPath(aValue, false), aValue);
      var lPath := Resolve(aRoot, aFolder, lUnescaped);
      var lType := if assigned(lPath) then ContentType(lPath) else nil;
      if assigned(lPath) and assigned(lType) then begin
        if assigned(aEncodeAsset) then
          exit aEncodeAsset(lPath, lType);
        exit AssetUrl(aRoot, lPath);
      end;
    end;

    class method Revision(aText: not nullable String): not nullable String;
    begin
      exit RevisionBytes(Encoding.UTF8.GetBytes(aText));
    end;

    class method AssetUrl(aRoot: not nullable String; aFile: not nullable String): not nullable String;
    begin
      var lEncoded: NSString := aFile.Substring(length(aRoot.TrimEnd('/')) + 1);
      exit "deck?file=" + lEncoded.stringByAddingPercentEncodingWithAllowedCharacters(NSCharacterSet.alphanumericCharacterSet);
    end;

    class method RevisionBytes(aBytes: not nullable array of Byte): not nullable String;
    begin
      var lDigest := new Byte[32];
      CC_SHA256(aBytes, UInt32(length(aBytes)), lDigest);
      var lResult := new StringBuilder;
      for each lByte in lDigest do
        lResult.Append("0123456789abcdef"[lByte shr 4]).Append("0123456789abcdef"[lByte and 15]);
      exit lResult.ToString as not nullable;
    end;

    class method CreateNew(aPath: not nullable String; aText: not nullable String);
    begin
      Write(aPath, aText, NSDataWritingOptions.DataWritingWithoutOverwriting);
    end;

    class method WriteAtomically(aPath: not nullable String; aText: not nullable String);
    begin
      Write(aPath, aText, NSDataWritingOptions.DataWritingAtomic);
    end;

  private

    class method Write(aPath: not nullable String; aText: not nullable String; aOptions: NSDataWritingOptions);
    begin
      var lData: NSData := new Binary(Encoding.UTF8.GetBytes(aText));
      var lError: NSError := nil;
      if not lData.writeToFile(aPath) options(aOptions) error(var lError) then
        raise new Exception(coalesce(lError:localizedDescription as String, "Could not save " + aPath));
    end;

  end;

end.
