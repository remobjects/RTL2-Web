namespace RemObjects.Elements.Slides;

type
  SlideFiles = public static partial class
  private

    [System.Runtime.InteropServices.DllImport('kernel32.dll', CharSet := System.Runtime.InteropServices.CharSet.Unicode, SetLastError := true)]
    class method CreateFileW(aName: System.String; aAccess, aShare: UInt32; aSecurity: IntPtr; aDisposition, aFlags: UInt32; aTemplate: IntPtr): Microsoft.Win32.SafeHandles.SafeFileHandle; external;
    [System.Runtime.InteropServices.DllImport('kernel32.dll', CharSet := System.Runtime.InteropServices.CharSet.Unicode, SetLastError := true)]
    class method GetFinalPathNameByHandleW(aFile: Microsoft.Win32.SafeHandles.SafeFileHandle; aBuffer: System.Text.StringBuilder; aLength, aFlags: UInt32): UInt32; external;

    class method WindowsPhysicalPath(aPath: not nullable String): not nullable String;
    begin
      using lHandle := CreateFileW(aPath, 0, 7, IntPtr.Zero, 3, $02000000, IntPtr.Zero) do begin
        if lHandle.IsInvalid then raise new System.ComponentModel.Win32Exception;
        var lBuffer := new System.Text.StringBuilder(512);
        loop begin
          var lSize := GetFinalPathNameByHandleW(lHandle, lBuffer, UInt32(lBuffer.Capacity), 0);
          if lSize = 0 then raise new System.ComponentModel.Win32Exception;
          if lSize < lBuffer.Capacity then break;
          lBuffer.EnsureCapacity(Integer(lSize) + 1);
        end;
        var lResult: String := lBuffer.ToString;
        if lResult.StartsWith('\\?\UNC\', true) then exit '\\' + lResult.Substring(8);
        if lResult.StartsWith('\\?\') then exit lResult.Substring(4);
        exit lResult;
      end;
    end;

    [System.Runtime.InteropServices.DllImport('libc', SetLastError := true)]
    class method realpath(aPath: System.String; aBuffer: IntPtr): IntPtr; external;
    [System.Runtime.InteropServices.DllImport('libc')]
    class method free(aBuffer: IntPtr); external;

    class method PhysicalPath(aPath: not nullable String): not nullable String;
    begin
      if System.IO.Path.DirectorySeparatorChar = '\' then
        exit WindowsPhysicalPath(aPath);

      var lBuffer := realpath(aPath, IntPtr.Zero);
      if lBuffer = IntPtr.Zero then
        raise new System.IO.IOException("Could not resolve " + aPath, new System.ComponentModel.Win32Exception);
      try
        exit System.Runtime.InteropServices.Marshal.PtrToStringAnsi(lBuffer) as not nullable;
      finally
        free(lBuffer);
      end;
    end;

    class method IsRegularFile(aPath: not nullable String): Boolean;
    begin
      exit System.IO.File.Exists(aPath) and not System.IO.File.GetAttributes(aPath).HasFlag(System.IO.FileAttributes.ReparsePoint);
    end;

    class method CoordinateWrite(aPath: not nullable String; aReplacing: Boolean; aAction: not nullable SlideDocumentWrite);
    begin
      var lKey := if System.IO.Path.DirectorySeparatorChar = '\' then aPath.ToUpperInvariant else aPath;
      using lMutex := new System.Threading.Mutex(false, 'Presents.Slides.' + Revision(lKey)) do begin
        try
          lMutex.WaitOne;
        except
          on System.Threading.AbandonedMutexException do begin end;
        end;
        try
          aAction();
        finally
          lMutex.ReleaseMutex;
        end;
      end;
    end;

    class method PendingPackage(aPath: not nullable String): not nullable String;
    begin
      var lKey := if System.IO.Path.DirectorySeparatorChar = '\' then aPath.ToUpperInvariant else aPath;
      exit Path.Combine(Path.GetParentDirectory(aPath), '.slides-converting-' + Revision(lKey));
    end;

    // The marker stays outside the package. It identifies a preparation left
    // by this writer after an interruption, including before the first rename.
    class method IsPrepared(aStage, aPath: not nullable String): Boolean;
    begin
      var lMarker := Path.Combine(aStage, 'document');
      exit (CanonicalPath(aStage) = aStage) and IsRegularFile(lMarker) and
        (PendingPackage(File.ReadText(lMarker)) = PendingPackage(aPath));
    end;

    class method FinishBundle(aStage, aPath: not nullable String);
    begin
      var lPackage := Path.Combine(aStage, 'package');
      System.IO.Directory.Move(lPackage, aPath);
      System.IO.File.Delete(Path.Combine(aStage, 'document'));
      System.IO.Directory.Delete(aStage);
    end;

    class method RecoverBundle(aPath: not nullable String);
    begin
      var lStage := PendingPackage(aPath);
      if not Folder.Exists(lStage) then exit;
      CoordinateWrite(aPath, true, () -> begin
        if File.Exists(aPath) or Folder.Exists(aPath) then exit;
        var lPackage := Path.Combine(lStage, 'package');
        if IsPrepared(lStage, aPath) and (CanonicalPath(lPackage) = lPackage) and
            IsRegularFile(Path.Combine(lPackage, 'slides.md')) then FinishBundle(lStage, aPath);
      end);
    end;

    class method CopyNarration(aFrom, aTo: not nullable String);
    begin
      if PhysicalPath(aFrom) <> aFrom then raise new Exception("Cannot package linked narration: " + aFrom);
      System.IO.Directory.CreateDirectory(aTo);
      for each lFile in System.IO.Directory.EnumerateFiles(aFrom) do begin
        if not IsRegularFile(lFile) then raise new Exception("Cannot package linked audio: " + lFile);
        System.IO.File.Copy(lFile, Path.Combine(aTo, Path.GetFileName(lFile)));
      end;
      for each lDir in System.IO.Directory.EnumerateDirectories(aFrom) do
        CopyNarration(lDir, Path.Combine(aTo, Path.GetFileName(lDir)));
    end;

    class method PublishBundle(lPath: not nullable String);
    begin
      var lPending := PendingPackage(lPath);
      var lStage := lPending + '-' + Guid.NewGuid.ToString;
      var lPackage := Path.Combine(lStage, 'package');
      System.IO.Directory.CreateDirectory(lPackage);
      try
        System.IO.File.WriteAllText(Path.Combine(lStage, 'document'), lPath);
        var lLegacy := Path.ChangeExtension(lPath, nil) + '.slides-performance';
        if Folder.Exists(lLegacy) then CopyNarration(lLegacy, Path.Combine(lPackage, 'performance'));
        if Folder.Exists(lPending) then begin
          var lOldPackage := Path.Combine(lPending, 'package');
          if not IsPrepared(lPending, lPath) or (CanonicalPath(lOldPackage) <> lOldPackage) or
              Path.Combine(lOldPackage, 'slides.md').FileOrFolderExists then
            raise new Exception("An existing conversion needs review at " + lPending);
          // At this point the original still exists and the old package contains
          // only copies. This lock excludes concurrent writes by either app.
          System.IO.Directory.Delete(lPending, true);
        end;
        System.IO.Directory.Move(lStage, lPending);
        var lMovedSource := Path.Combine(lPending, 'package', 'slides.md');
        System.IO.File.Move(lPath, lMovedSource);
        try
          FinishBundle(lPending, lPath);
        except
          // Leave a recoverable package if the filesystem also refuses rollback.
          if File.Exists(lMovedSource) and not lPath.FileOrFolderExists then
            System.IO.File.Move(lMovedSource, lPath);
          raise;
        end;
      finally
        if Folder.Exists(lStage) then System.IO.Directory.Delete(lStage, true);
      end;
    end;

    class method Digest(aBytes: not nullable array of Byte): not nullable array of Byte;
    begin
      using lHash := System.Security.Cryptography.SHA256.Create do
        exit lHash.ComputeHash(aBytes) as not nullable;
    end;

    [System.Runtime.InteropServices.DllImport('kernel32.dll', CharSet := System.Runtime.InteropServices.CharSet.Unicode, SetLastError := true)]
    class method MoveFileExW(aSource, aDestination: System.String; aFlags: UInt32): Boolean; external;
    [System.Runtime.InteropServices.DllImport('libc', SetLastError := true)]
    class method rename(aSource, aDestination: System.String): Integer; external;

    class method Write(aPath: not nullable String; aText: not nullable String; aReplace: Boolean);
    begin
      var lTemp := Path.Combine(Path.GetParentDirectory(aPath), '.slides-write-' + Guid.NewGuid.ToString);
      try
        System.IO.File.WriteAllBytes(lTemp, Encoding.UTF8.GetBytes(aText));
        if not aReplace then
          System.IO.File.Move(lTemp, aPath)
        else if System.IO.Path.DirectorySeparatorChar = '\' then begin
          if not MoveFileExW(lTemp, aPath, 1 { MOVEFILE_REPLACE_EXISTING }) then
            raise new System.IO.IOException("Could not replace " + aPath, new System.ComponentModel.Win32Exception);
        end
        else if rename(lTemp, aPath) <> 0 then
          raise new System.IO.IOException("Could not replace " + aPath, new System.ComponentModel.Win32Exception);
      finally
        System.IO.File.Delete(lTemp);
      end;
    end;

  end;
end.
