namespace RemObjects.Elements.Slides;

[System.Runtime.InteropServices.DllImport('/usr/lib/system/libcommonCrypto.dylib')]
method CC_SHA256(aBytes: array of Byte; aLength: UInt32; aDigest: array of Byte): IntPtr; external;

[System.Runtime.InteropServices.DllImport('/usr/lib/libSystem.B.dylib')]
method renamex_np(aOld, aNew: ^AnsiChar; aFlags: UInt32): Integer; external;

type
  SlideFiles = public static partial class
  private

    class method PhysicalPath(aPath: not nullable String): not nullable String;
    begin
      exit (aPath as NSString).stringByResolvingSymlinksInPath as not nullable String;
    end;

    class method IsRegularFile(aPath: not nullable String): Boolean;
    begin
      var lAttributes := NSFileManager.defaultManager.attributesOfItemAtPath(aPath) error(nil);
      exit assigned(lAttributes) and (lAttributes.fileType = NSFileTypeRegular);
    end;

    class method RecoverBundle(aPath: not nullable String);
    begin
      // Cocoa publishes the package with a single atomic exchange.
    end;

    class method PublishBundle(lPath: not nullable String);
    begin
      var lStage := Path.Combine(Path.GetParentDirectory(lPath), ".slides-package-" + Guid.NewGuid.ToString);
      Folder.Create(lStage);
      var lRemoveStage := true;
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
        var lMarkdown := Path.Combine(lStage, "slides.md");
        if not lManager.linkItemAtPath(lPath) toPath(lMarkdown) error(var lIOError) then
          raise new Exception(lIOError.localizedDescription);
        var lOriginal := lManager.attributesOfItemAtPath(lMarkdown) error(var lIOError);
        if not assigned(lOriginal) then raise new Exception(lIOError.localizedDescription);
        // RENAME_SWAP publishes the complete directory and retains the original file until success.
        if renamex_np(NSString(lStage).fileSystemRepresentation, NSString(lPath).fileSystemRepresentation, 2) <> 0 then
          raise new Exception("The filesystem could not exchange the Slides file and its prepared package.");
        // A non-coordinating editor can atomically replace the file between link and swap.
        // In that case the exchange returned its newer file. Preserve it even if reconciliation fails.
        lRemoveStage := false;
        var lDisplaced := lManager.attributesOfItemAtPath(lStage) error(var lIOError);
        if not assigned(lDisplaced) then raise new Exception("Check the original Slides file at " + lStage);
        if lDisplaced.fileSystemFileNumber <> lOriginal.fileSystemFileNumber then begin
          var lPublished := Path.Combine(lPath, "slides.md");
          var lCurrent := lManager.attributesOfItemAtPath(lPublished) error(var lIOError);
          if (lDisplaced.fileType <> NSFileTypeRegular) or not assigned(lCurrent)
              or (lCurrent.fileSystemFileNumber <> lOriginal.fileSystemFileNumber)
              or (renamex_np(NSString(lStage).fileSystemRepresentation, NSString(lPublished).fileSystemRepresentation, 0) <> 0) then
            raise new Exception("The deck changed during conversion. Its other version is preserved at " + lStage);
        end;
        lRemoveStage := true;
      finally
        if lRemoveStage then NSFileManager.defaultManager.removeItemAtPath(lStage) error(nil);
      end;
    end;

    class method CoordinateWrite(aPath: not nullable String; aReplacing: Boolean; aAction: not nullable SlideDocumentWrite);
    begin
      var lCoordinator := new NSFileCoordinator withFilePresenter(nil);
      var lError: NSError := nil;
      var lFailure: nullable String;
      lCoordinator.coordinateWritingItemAtURL(NSURL.fileURLWithPath(aPath)) options(if aReplacing then NSFileCoordinatorWritingOptions.ForReplacing else NSFileCoordinatorWritingOptions(0))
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

    class method Digest(aBytes: not nullable array of Byte): not nullable array of Byte;
    begin
      result := new Byte[32];
      CC_SHA256(aBytes, UInt32(length(aBytes)), result);
    end;

    class method Write(aPath: not nullable String; aText: not nullable String; aReplace: Boolean);
    begin
      var lData: NSData := new Binary(Encoding.UTF8.GetBytes(aText));
      var lError: NSError := nil;
      if not lData.writeToFile(aPath) options(if aReplace then NSDataWritingOptions.DataWritingAtomic else NSDataWritingOptions.DataWritingWithoutOverwriting) error(var lError) then
        raise new Exception(coalesce(lError:localizedDescription as String, "Could not save " + aPath));
    end;

  end;

end.
