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
}
