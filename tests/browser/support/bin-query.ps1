# Reads how many items and bytes a drive's Recycle Bin holds (SHQueryRecycleBinW). Read only: it opens, empties and restores nothing.
param([string]$Root = 'C:\')
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class BinQuery {
    [StructLayout(LayoutKind.Sequential)]
    public struct SHQUERYRBINFO { public int cbSize; public long i64Size; public long i64NumItems; }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    public static extern int SHQueryRecycleBinW(string root, ref SHQUERYRBINFO info);
    public static string Read(string root) {
        SHQUERYRBINFO i = new SHQUERYRBINFO(); i.cbSize = Marshal.SizeOf(typeof(SHQUERYRBINFO));
        int hr = SHQueryRecycleBinW(root, ref i);
        if (hr != 0) return "error " + hr;
        return i.i64NumItems + " " + i.i64Size;
    }
}
'@
[BinQuery]::Read($Root)
