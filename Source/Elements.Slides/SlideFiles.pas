namespace RemObjects.Elements.Slides;

type
  SlideDocumentWrite = assembly block;
  SlideAssetEncoder = public block(aPath: not nullable String; aType: not nullable String): not nullable String;

  SlideFiles = public static partial class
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
        lPath := lParent as not nullable ;
      end;
      // Resolve an existing ancestor first so missing files use the same
      // spelling as the workspace, including macOS aliases such as /tmp.
      lPath := PhysicalPath(lPath);
      while lMissing.Count > 0 do
        lPath := Path.Combine(lPath, lMissing.Pop) as not nullable;
      exit lPath;
    end;

    class method IsWithin(aRoot: not nullable String; aPath: not nullable String): Boolean;
    begin
      exit aPath.StartsWith(aRoot.TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar);
    end;

    // The public document URL stays the same for a Markdown file and a package.
    class method DeckSource(aPath: not nullable String): not nullable String;
    begin
      if not aPath.EndsWith(".slides", true) then exit aPath;
      if not File.Exists(aPath) and not Folder.Exists(aPath) then RecoverBundle(aPath);
      if not Folder.Exists(aPath) then exit aPath;
      var lSource := Path.Combine(aPath, "slides.md");
      if not IsRegularFile(lSource) then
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
      CoordinateWrite(lPath, true, () -> begin
        if not DeckExists(lPath) then raise new Exception("The Slides document is missing or invalid.");
        if Folder.Exists(lPath) then exit;
        PublishBundle(lPath);
      end);
    end;

    // Serialize edits and package conversion using the same public document URL.
    class method TryWriteSource(aPath, aExpected, aText: not nullable String): Boolean;
    begin
      var lSaved := false;
      CoordinateWrite(aPath, false, () -> begin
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
      var lRelative := aFile.Substring(length(aRoot.TrimEnd(Path.DirectorySeparatorChar)) + 1).Replace(Path.DirectorySeparatorChar, '/');
      var lUrl := new StringBuilder("deck?file=");
      for each b in Encoding.UTF8.GetBytes(lRelative) do begin
        var c := Char(b);
        if c in ['a'..'z', 'A'..'Z', '0'..'9'] then
          lUrl.Append(c)
        else
          lUrl.Append('%').Append("0123456789ABCDEF"[b shr 4]).Append("0123456789ABCDEF"[b and 15]);
      end;
      exit lUrl.ToString;
    end;

    class method RevisionBytes(aBytes: not nullable array of Byte): not nullable String;
    begin
      var lDigest := Digest(aBytes);
      var lResult := new StringBuilder;
      for each lByte in lDigest do
        lResult.Append("0123456789abcdef"[lByte shr 4]).Append("0123456789abcdef"[lByte and 15]);
      exit lResult.ToString as not nullable;
    end;

    class method CreateNew(aPath: not nullable String; aText: not nullable String);
    begin
      Write(aPath, aText, false);
    end;

    class method WriteAtomically(aPath: not nullable String; aText: not nullable String);
    begin
      Write(aPath, aText, true);
    end;

  end;
end.
