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
}
