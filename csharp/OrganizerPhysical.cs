using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;
public static class OrganizerPhysical {
    [StructLayout(LayoutKind.Sequential)]
    struct Info { public uint Attributes; public uint C1, C2, A1, A2, W1, W2; public uint VolumeSerial; public uint SizeHigh, SizeLow, Links, IndexHigh, IndexLow; }
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GetFileInformationByHandle(SafeFileHandle handle, out Info info);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern uint GetFinalPathNameByHandleW(SafeFileHandle handle, StringBuilder buffer, uint size, uint flags);
    // "VOLUME:FILEID|real path", or null when the item cannot be opened.
    public static string Identify(string path) {
        string full = path.StartsWith(@"\\?\") ? path : (path.StartsWith(@"\\") ? @"\\?\UNC\" + path.Substring(2) : @"\\?\" + path);
        using (SafeFileHandle handle = CreateFileW(full, 0x80, 7, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero)) {
            if (handle.IsInvalid) return null;
            Info info;
            if (!GetFileInformationByHandle(handle, out info)) return null;
            StringBuilder buffer = new StringBuilder(1024);
            uint length = GetFinalPathNameByHandleW(handle, buffer, (uint)buffer.Capacity, 0);
            if (length > buffer.Capacity) { buffer = new StringBuilder((int)length + 1); length = GetFinalPathNameByHandleW(handle, buffer, (uint)buffer.Capacity, 0); }
            string real = length > 0 ? buffer.ToString() : "";
            if (real.StartsWith(@"\\?\UNC\")) real = @"\\" + real.Substring(8);
            else if (real.StartsWith(@"\\?\")) real = real.Substring(4);
            return info.VolumeSerial.ToString("X8") + ":" + ((((ulong)info.IndexHigh) << 32) | info.IndexLow).ToString("X16") + "|" + real;
        }
    }

    // One entry of a folder listing (WIN32_FIND_DATAW). Reserved0 holds the reparse tag of an entry that has
    // FILE_ATTRIBUTE_REPARSE_POINT (0x400).
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct FindData {
        public uint Attributes; public uint C1, C2, A1, A2, W1, W2; public uint SizeHigh, SizeLow; public uint Reserved0, Reserved1;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string ShortName;
    }
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr FindFirstFileExW(string name, int infoLevel, out FindData data, int searchOp, IntPtr filter, uint flags);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool FindNextFileW(IntPtr handle, out FindData data);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool FindClose(IntPtr handle);
    static readonly IntPtr NoHandle = new IntPtr(-1);
    static string LongPath(string path) { return path.StartsWith(@"\\?\") ? path : (path.StartsWith(@"\\") ? @"\\?\UNC\" + path.Substring(2) : @"\\?\" + path); }

    // The reparse tag of every entry of a folder that has one, by name. Read from the folder's own listing
    // (FindExInfoBasic, FIND_FIRST_EX_LARGE_FETCH): no entry is opened, so nothing is downloaded and no link is
    // followed. null when the folder cannot be listed.
    public static Dictionary<string, uint> ReparseTags(string folder) {
        Dictionary<string, uint> tags = new Dictionary<string, uint>(StringComparer.OrdinalIgnoreCase);
        FindData data;
        IntPtr handle = FindFirstFileExW(LongPath(folder.TrimEnd('\\')) + @"\*", 1, out data, 0, IntPtr.Zero, 2);
        if (handle == NoHandle) return Marshal.GetLastWin32Error() == 2 ? tags : null;
        try {
            do {
                if ((data.Attributes & 0x400) != 0 && data.Name != "." && data.Name != "..") tags[data.Name] = data.Reserved0;
            } while (FindNextFileW(handle, out data));
            // Anything but ERROR_NO_MORE_FILES: the listing stopped part way.
            if (Marshal.GetLastWin32Error() != 18) return null;
        } finally { FindClose(handle); }
        return tags;
    }

    // The reparse tag of one item: 0 when it has none (a drive root has none), 0xFFFFFFFF when it cannot be read.
    // Read from the listing of the folder it is in, as above: the item itself is not opened.
    public static uint ReparseTag(string path) {
        string trimmed = path.TrimEnd('\\');
        if (trimmed.Length == 0 || trimmed.EndsWith(":")) return 0;
        FindData data;
        IntPtr handle = FindFirstFileExW(LongPath(trimmed), 1, out data, 0, IntPtr.Zero, 0);
        if (handle == NoHandle) return 0xFFFFFFFF;
        FindClose(handle);
        return (data.Attributes & 0x400) != 0 ? data.Reserved0 : 0;
    }

    // The record of a move to another drive (Write-MoveJournalFile, src\Moving.ps1), written whole. A temporary file next
    // to it is made and opened with no sharing, so that no other program opens it until it has taken the record's place;
    // it is written, flushed to the disk itself, and renamed over the record with POSIX semantics (FileRenameInfoEx:
    // REPLACE_IF_EXISTS | POSIX_SEMANTICS), which replaces the record in one step also while a program reads it with delete
    // sharing (that program goes on reading the record it opened); then flushed again. Each flush (FlushFileBuffers) has
    // the drive write out its own cache too, so a power cut leaves the old record or the new one, whole. Opening it
    // write-through instead (FILE_FLAG_WRITE_THROUGH) took about a quarter of the time, but Windows documents that the
    // drive's own cache is written through only together with FILE_FLAG_NO_BUFFERING (CreateFile, Caching Behavior), and
    // PostgreSQL's notes on reliability say a write-through write on Windows needs the drive's write caching turned off to
    // be safe; flushes need no such setting. Only where this Windows or the file
    // system has no such rename (FAT, some network drives), the plain rename once the file is closed (MoveFileEx:
    // REPLACE_EXISTING | WRITE_THROUGH). Either way the record is the old one or the new one at every moment, never
    // missing. Returns "posix", or "movefileex:" and the Windows error of the rename that was not supported. Throws an
    // IOException with Windows' reason when it cannot, as when a program holds the record or the temporary file without
    // delete sharing; the temporary file may then be left, whole. Whatever has the temporary file's name before is removed
    // by that name first, and the file is made new without following a link: a link put at that name (to a file or a
    // folder) is removed itself, and what it points to is never written, moved into Data or removed.
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern uint GetFileAttributesW(string name);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool DeleteFileW(string name);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool RemoveDirectoryW(string name);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool WriteFile(SafeFileHandle file, byte[] buffer, int count, out int written, IntPtr overlapped);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool FlushFileBuffers(SafeFileHandle file);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool SetFileInformationByHandle(SafeFileHandle file, int infoClass, IntPtr info, uint size);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool MoveFileExW(string existing, string replacement, uint flags);
    // FILE_RENAME_INFO up to its name: Flags (FileRenameInfoEx), RootDirectory, FileNameLength.
    [StructLayout(LayoutKind.Sequential)]
    struct RenameHeader { public uint Flags; public IntPtr Root; public uint Length; }
    static System.IO.IOException Failure(int error) { return new System.IO.IOException(new System.ComponentModel.Win32Exception(error).Message, unchecked((int)0x80070000) | error); }
    public static string WriteReplacing(string path, string temporary, byte[] bytes) { return Write(path, temporary, bytes, true); }
    // The same, but the rename does not replace anything at the path: when a file has that name by then, it throws
    // (ERROR_ALREADY_EXISTS or ERROR_FILE_EXISTS), and that file stays as it is. For a record put back from its .tmp
    // (Restore-MoveJournalFromTemporary), so that it never takes the place of a record written meanwhile.
    public static string WriteNew(string path, string temporary, byte[] bytes) { return Write(path, temporary, bytes, false); }
    static string Write(string path, string temporary, byte[] bytes, bool replace) {
        string target = LongPath(path), source = LongPath(temporary);
        // What has that name now, by its name: a file or a link to a file (DeleteFile removes the link itself), or a link
        // to a folder (RemoveDirectory removes the link itself). A real folder of that name stays, and the create fails.
        uint attributes = GetFileAttributesW(source);
        if (attributes != 0xFFFFFFFF) {
            bool folder = (attributes & 0x10) != 0, link = (attributes & 0x400) != 0;
            if (folder && link) { if (!RemoveDirectoryW(source)) throw Failure(Marshal.GetLastWin32Error()); }
            else if (!folder) { if (!DeleteFileW(source)) throw Failure(Marshal.GetLastWin32Error()); }
        }
        // GENERIC_WRITE and DELETE (for the rename), no sharing, CREATE_NEW with FILE_FLAG_OPEN_REPARSE_POINT: a file or
        // link made at that name in between is neither followed nor written over (ERROR_FILE_EXISTS, and a later try).
        int unsupported = 0;
        using (SafeFileHandle file = CreateFileW(source, 0x40000000 | 0x00010000, 0, IntPtr.Zero, 1, 0x80 | 0x00200000, IntPtr.Zero)) {
            if (file.IsInvalid) throw Failure(Marshal.GetLastWin32Error());
            int written;
            if (!WriteFile(file, bytes, bytes.Length, out written, IntPtr.Zero)) throw Failure(Marshal.GetLastWin32Error());
            if (written != bytes.Length) throw new System.IO.IOException("the record was written only in part (" + written + " of " + bytes.Length + " bytes)");
            if (!FlushFileBuffers(file)) throw Failure(Marshal.GetLastWin32Error());
            byte[] name = Encoding.Unicode.GetBytes(target);
            int offset = (int)Marshal.OffsetOf(typeof(RenameHeader), "Length") + 4;
            int size = offset + name.Length + 2;
            IntPtr info = Marshal.AllocHGlobal(size);
            try {
                RenameHeader header = new RenameHeader();
                header.Flags = replace ? 0x1u | 0x2u : 0x2u;
                header.Root = IntPtr.Zero;
                header.Length = (uint)name.Length;
                Marshal.StructureToPtr(header, info, false);
                Marshal.Copy(name, 0, IntPtr.Add(info, offset), name.Length);
                Marshal.WriteInt16(info, offset + name.Length, 0);
                if (SetFileInformationByHandle(file, 22, info, (uint)size)) { FlushFileBuffers(file); return "posix"; }
                unsupported = Marshal.GetLastWin32Error();
                // Not supported here (ERROR_INVALID_FUNCTION, ERROR_NOT_SUPPORTED, ERROR_INVALID_PARAMETER,
                // ERROR_INVALID_LEVEL); any other error, such as access denied or a sharing violation, is the caller's.
                if (unsupported != 1 && unsupported != 50 && unsupported != 87 && unsupported != 124) throw Failure(unsupported);
            } finally { Marshal.FreeHGlobal(info); }
        }
        if (!MoveFileExW(source, target, replace ? 0x1u | 0x8u : 0x8u)) throw Failure(Marshal.GetLastWin32Error());
        return "movefileex:" + unsupported;
    }

    // Has Windows write what it holds of a folder or a file onto the disk itself (FlushFileBuffers, which has the drive
    // write out its own cache too), such as a name a rename just gave to something in that folder. GENERIC_WRITE (a
    // flush needs it), all sharing, and FILE_FLAG_BACKUP_SEMANTICS (a folder opens only so). A link at that path is
    // followed, as every folder on the way to it is: a folder that is a junction, or where another drive is mounted, is
    // where the rename happened, and its own link entry, on the drive that holds the link, is not. A flush only writes out
    // what Windows holds; it changes nothing. 0, or the Windows error of the open or the flush.
    public static int Flush(string path) {
        using (SafeFileHandle handle = CreateFileW(LongPath(path), 0x40000000, 7, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero)) {
            if (handle.IsInvalid) return Marshal.GetLastWin32Error();
            if (!FlushFileBuffers(handle)) return Marshal.GetLastWin32Error();
            return 0;
        }
    }

    // How many names (hard links) the file at a path has; a link at that name is not followed. -1 when it cannot be
    // opened or read. FILE_READ_ATTRIBUTES only, so a program that holds the file without sharing does not stop it.
    public static int Links(string path) {
        using (SafeFileHandle handle = CreateFileW(LongPath(path), 0x80, 7, IntPtr.Zero, 3, 0x02000000 | 0x00200000, IntPtr.Zero)) {
            if (handle.IsInvalid) return -1;
            Info info;
            if (!GetFileInformationByHandle(handle, out info)) return -1;
            return (int)info.Links;
        }
    }

    // The photo review: a file opened for reading only when that handle leads to the path given. FILE_FLAG_OPEN_NO_RECALL
    // (0x00100000) keeps a file that a cloud provider holds online only where it is: it fails instead of downloading. The
    // final path of the open handle must be the path given (with a subst drive read as the folder it stands for), so a
    // file that is a link, or a junction or link anywhere on the way, is refused: what is read is what the results name.
    // null, with the reason in 'why', when it is refused or cannot be opened. With holdName the file is opened without
    // FILE_SHARE_DELETE: while the stream is open the file cannot be renamed or deleted, nor the folders it is in renamed.
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern uint QueryDosDeviceW(string device, StringBuilder target, uint size);
    public static System.IO.FileStream OpenReadExact(string path, out string why) { return OpenReadExact(path, false, out why); }
    public static System.IO.FileStream OpenReadExact(string path, bool holdName, out string why) {
        why = null;
        SafeFileHandle handle = CreateFileW(LongPath(path), 0x80000000, holdName ? 3u : 7u, IntPtr.Zero, 3, 0x00100000 | 0x08000000, IntPtr.Zero);
        if (handle.IsInvalid) {
            int error = Marshal.GetLastWin32Error();
            handle.Dispose();
            why = "it could not be opened (" + new System.ComponentModel.Win32Exception(error).Message.TrimEnd('.') + ")";
            return null;
        }
        string real = FinalPath(handle);
        string expected = WithoutSubst(path);
        if (real == null || !string.Equals(real.TrimEnd('\\'), expected.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase)) {
            handle.Dispose();
            why = real == null ? "where it really is on disk could not be read" : "the path leads elsewhere on disk now (" + real + "), through a link or junction";
            return null;
        }
        return new System.IO.FileStream(handle, System.IO.FileAccess.Read, 65536);
    }
    // A Location shown in File Explorer: the folder it opens, held open until Windows has been asked, only when that
    // handle leads to the path given (as OpenReadExact checks it), so what File Explorer shows is what the results name.
    // FILE_LIST_DIRECTORY (FILE_READ_DATA for a file) and FILE_READ_ATTRIBUTES: a handle with attribute access alone
    // takes no part in sharing, so it would stop no rename. FILE_FLAG_BACKUP_SEMANTICS opens a folder, and
    // FILE_FLAG_OPEN_NO_RECALL downloads nothing. Opened without FILE_SHARE_DELETE: while it is held it cannot be renamed
    // or deleted, nor the folders it is in renamed. null, with the reason in 'why', when it is refused or cannot be
    // opened. The handle is closed on every way out but the one that returns it, a throw included.
    public static SafeFileHandle HoldExact(string path, out string why) {
        why = null;
        SafeFileHandle handle = CreateFileW(LongPath(path), 0x81, 3, IntPtr.Zero, 3, 0x02000000 | 0x00100000, IntPtr.Zero);
        int error = Marshal.GetLastWin32Error();
        bool kept = false;
        try {
            if (handle.IsInvalid) {
                why = "it could not be opened (" + new System.ComponentModel.Win32Exception(error).Message.TrimEnd('.') + ")";
                return null;
            }
            string real = FinalPath(handle);
            if (real == null) { why = "where it really is on disk could not be read"; return null; }
            string expected = WithoutSubst(path);
            if (!string.Equals(real.TrimEnd('\\'), expected.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase)) {
                why = "the path leads elsewhere on disk now (" + real + "), through a link or junction";
                return null;
            }
            kept = true;
            return handle;
        } finally {
            if (!kept) handle.Dispose();
        }
    }
    static string FinalPath(SafeFileHandle handle) {
        StringBuilder buffer = new StringBuilder(1024);
        uint length = GetFinalPathNameByHandleW(handle, buffer, (uint)buffer.Capacity, 0);
        if (length > buffer.Capacity) { buffer = new StringBuilder((int)length + 1); length = GetFinalPathNameByHandleW(handle, buffer, (uint)buffer.Capacity, 0); }
        if (length == 0) return null;
        string real = buffer.ToString();
        if (real.StartsWith(@"\\?\UNC\")) return @"\\" + real.Substring(8);
        if (real.StartsWith(@"\\?\")) return real.Substring(4);
        return real;
    }
    // "X:\rest" on a drive made with subst or mapped to a network share: the folder or share the drive stands for, then
    // the rest. Any other path is returned as it is.
    static string WithoutSubst(string path) {
        if (path.Length < 2 || path[1] != ':') return path;
        StringBuilder target = new StringBuilder(1024);
        if (QueryDosDeviceW(path.Substring(0, 2), target, (uint)target.Capacity) == 0) return path;
        string folder = DosTargetToPath(target.ToString());
        return folder == null ? path : folder + path.Substring(2);
    }
    // What a drive letter's device (QueryDosDevice) stands for as a path, without a closing backslash, or null for a drive
    // of its own (\Device\HarddiskVolume3 and the like):
    //   \??\C:\Photos                                       C:\Photos              (subst)
    //   \??\UNC\server\share                                \\server\share         (subst of a share)
    //   \Device\LanmanRedirector\;Z:0000000000012345\server\share   \\server\share (a mapped network drive; also the
    //   \Device\Mup\;LanmanRedirector\;Z:...\server\share form and other redirectors, such as WebDAV)
    public static string DosTargetToPath(string device) {
        if (string.IsNullOrEmpty(device)) return null;
        if (device.StartsWith(@"\??\UNC\")) return @"\\" + device.Substring(8).TrimEnd('\\');
        if (device.StartsWith(@"\??\")) return device.Substring(4).TrimEnd('\\');
        if (device.StartsWith(@"\Device\")) {
            int mark = device.LastIndexOf(@"\;", StringComparison.Ordinal);
            if (mark < 0) return null;
            int share = device.IndexOf('\\', mark + 2);
            if (share < 0 || share + 1 >= device.Length) return null;
            return @"\\" + device.Substring(share + 1).TrimEnd('\\');
        }
        return null;
    }

    // What Windows runs to open a file type with the "open" verb, the one the organizer asks for (AssocQueryString): the
    // command line (ASSOCSTR_COMMAND, 1) or, for an app from the Store, its app ID (ASSOCSTR_APPID, 20). null when there is
    // none.
    [DllImport("shlwapi.dll", CharSet = CharSet.Unicode)]
    static extern uint AssocQueryStringW(uint flags, uint what, string assoc, string extra, StringBuilder text, ref uint length);
    public static string Association(string extension, bool appId) {
        uint length = 2048;
        StringBuilder text = new StringBuilder((int)length);
        // ASSOCF_INIT_IGNOREUNKNOWN (0x400): no answer for a type Windows has no app for, rather than "Open with".
        uint result = AssocQueryStringW(0x400, appId ? 20u : 1u, extension, "open", text, ref length);
        return result == 0 && text.Length > 0 ? text.ToString() : null;
    }

    // The page a running organizer leaves for a second start from its folder (Publish-OrganizerPage, src\Server.ps1): a
    // section that only this Windows account may open, labelled with the organizer's own integrity level with no read up,
    // so that a program of the same account at a lower level cannot read the page's key either: one at Low integrity, or,
    // when the organizer runs as administrator (High), any program the account runs without it. Made only when no section
    // of that name is there yet: one another program made first is its own, and it could read it. The handle returned
    // keeps the section while the organizer opens it by name; dispose it then.
    [StructLayout(LayoutKind.Sequential)]
    struct SecurityAttributes { public int Length; public IntPtr Descriptor; public int Inherit; }
    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool GetTokenInformation(IntPtr token, int informationClass, IntPtr information, int length, out int returned);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool ConvertStringSecurityDescriptorToSecurityDescriptorW(string sddl, uint revision, out IntPtr descriptor, out uint size);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern SectionHandle CreateFileMappingW(IntPtr file, ref SecurityAttributes security, uint protect, uint sizeHigh, uint sizeLow, string name);
    [DllImport("kernel32.dll")]
    static extern IntPtr LocalFree(IntPtr memory);
    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr handle);
    public sealed class SectionHandle : SafeHandleZeroOrMinusOneIsInvalid {
        SectionHandle() : base(true) { }
        protected override bool ReleaseHandle() { return CloseHandle(handle); }
    }
    // The integrity level of this process's token, as a SID (S-1-16-8192 for Medium, S-1-16-12288 for High).
    static string IntegrityLevel(IntPtr token) {
        int length;
        GetTokenInformation(token, 25, IntPtr.Zero, 0, out length);    // TokenIntegrityLevel: the size first
        if (length <= 0) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        IntPtr label = Marshal.AllocHGlobal(length);
        try {
            if (!GetTokenInformation(token, 25, label, length, out length)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            // TOKEN_MANDATORY_LABEL: its first field points to the level's SID, inside the same buffer.
            return new System.Security.Principal.SecurityIdentifier(Marshal.ReadIntPtr(label)).Value;
        } finally { Marshal.FreeHGlobal(label); }
    }
    public static SectionHandle CreatePageSection(string name, int size) {
        string sddl;
        using (System.Security.Principal.WindowsIdentity identity = System.Security.Principal.WindowsIdentity.GetCurrent()) {
            // The owner is the account itself, also when the organizer runs as administrator (whose objects the
            // Administrators group would own otherwise): PageSectionProblem checks it.
            sddl = "O:" + identity.User.Value + "D:P(A;;GA;;;" + identity.User.Value + ")S:(ML;;NWNR;;;" + IntegrityLevel(identity.Token) + ")";
        }
        IntPtr descriptor; uint descriptorSize;
        if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl, 1, out descriptor, out descriptorSize)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        try {
            SecurityAttributes security = new SecurityAttributes();
            security.Length = Marshal.SizeOf(typeof(SecurityAttributes));
            security.Descriptor = descriptor;
            SectionHandle section = CreateFileMappingW(new IntPtr(-1), ref security, 0x04, 0, (uint)size, name);
            int error = Marshal.GetLastWin32Error();
            if (section.IsInvalid) throw new System.ComponentModel.Win32Exception(error);
            // ERROR_ALREADY_EXISTS: the handle is to the section that was there, with its own security.
            if (error == 183) { section.Dispose(); throw new System.IO.IOException("another program made a section of that name first (" + name + ")"); }
            return section;
        } finally { LocalFree(descriptor); }
    }

    // What a second start checks before it reads a page (Read-OrganizerPage): that the section is one an organizer of this
    // Windows account left, owned by the account and labelled at a level not below this process's own. A program that made
    // a section of that name first, of another account, at Low integrity or with default security (no label), does not
    // pass, so its page is not opened and its "stopping" is not waited for. Null when it passes, otherwise why not. The
    // handle needs the right to read the section's security (MemoryMappedFileRights.ReadPermissions).
    [DllImport("advapi32.dll")]
    static extern uint GetSecurityInfo(SafeHandle handle, int objectType, uint information, out IntPtr owner, IntPtr group, IntPtr dacl, out IntPtr sacl, out IntPtr descriptor);
    public static string PageSectionProblem(SafeHandle section) {
        IntPtr owner, sacl, descriptor;
        // SE_KERNEL_OBJECT; OWNER_SECURITY_INFORMATION and LABEL_SECURITY_INFORMATION.
        uint result = GetSecurityInfo(section, 6, 0x1 | 0x10, out owner, IntPtr.Zero, IntPtr.Zero, out sacl, out descriptor);
        if (result != 0) return "its security could not be read (" + new System.ComponentModel.Win32Exception((int)result).Message + ")";
        try {
            using (System.Security.Principal.WindowsIdentity identity = System.Security.Principal.WindowsIdentity.GetCurrent()) {
                if (owner == IntPtr.Zero || !new System.Security.Principal.SecurityIdentifier(owner).Equals(identity.User)) return "it does not belong to this Windows account";
                int own = LevelOf(IntegrityLevel(identity.Token));
                int level = -1;
                if (sacl != IntPtr.Zero) {
                    // ACL: AceCount at offset 4, the entries from offset 8. Each entry: its type (byte 0), flags (byte 1)
                    // and size (bytes 2-3); a mandatory label (type 0x11) has its level's SID at offset 8. One with
                    // INHERIT_ONLY_ACE (0x08) is only for what is made inside the object, not the section's own label:
                    // Windows does not apply it to the section, so it is passed over.
                    int count = Marshal.ReadInt16(sacl, 4);
                    IntPtr ace = IntPtr.Add(sacl, 8);
                    for (int i = 0; i < count; i++) {
                        if (Marshal.ReadByte(ace, 0) == 0x11 && (Marshal.ReadByte(ace, 1) & 0x08) == 0) { level = LevelOf(new System.Security.Principal.SecurityIdentifier(IntPtr.Add(ace, 8)).Value); break; }
                        ace = IntPtr.Add(ace, (ushort)Marshal.ReadInt16(ace, 2));
                    }
                }
                return PageLabelProblem(level, own);
            }
        } finally { LocalFree(descriptor); }
    }
    // What PageSectionProblem says of a section's label (its level, or -1 for none) for a start at the level own. A start
    // run as administrator (High) finds the page of an organizer run without it (Medium) lower, and does not read it: the
    // reason for that one says so, so that the second start can say to use that organizer's window (Get-InstanceHeldText,
    // src\Server.ps1). A label below Medium is not an organizer's, and one at High or above is one run as administrator.
    public const string PageOfNonAdministrator = "its integrity label is lower than this start's, which runs as administrator: what left it runs without administrator rights";
    public static string PageLabelProblem(int level, int own) {
        if (level < 0) return "it has no integrity label, so no organizer left it";
        if (level >= own) return null;
        if (level >= 0x2000 && level < 0x3000 && own >= 0x3000) return PageOfNonAdministrator;
        return "its integrity label is lower than this start's";
    }
    // The level of an integrity level's SID (S-1-16-<level>).
    static int LevelOf(string sid) { return int.Parse(sid.Substring(sid.LastIndexOf('-') + 1), System.Globalization.CultureInfo.InvariantCulture); }
}
