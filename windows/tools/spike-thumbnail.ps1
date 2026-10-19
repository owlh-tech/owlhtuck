param([string]$src, [int]$layered)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class T {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [StructLayout(LayoutKind.Sequential)] public struct PROPS { public uint flags; public RECT dest; public RECT src; public byte opacity; public int visible; public int srcClientOnly; }
  [DllImport("dwmapi.dll")] public static extern int DwmRegisterThumbnail(IntPtr dst, IntPtr src, out IntPtr th);
  [DllImport("dwmapi.dll")] public static extern int DwmUpdateThumbnailProperties(IntPtr th, ref PROPS p);
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr v);
  [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
  [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr h, int i, int v);
  [DllImport("user32.dll")] public static extern bool SetLayeredWindowAttributes(IntPtr h, uint k, byte a, uint f);
}
'@
[T]::SetProcessDpiAwarenessContext([IntPtr](-4)) | Out-Null
$f = New-Object System.Windows.Forms.Form
$f.FormBorderStyle = 'None'; $f.StartPosition = 'Manual'; $f.Bounds = New-Object System.Drawing.Rectangle 1200, 300, 900, 700
$f.TopMost = $true; $f.ShowInTaskbar = $false; $f.BackColor = [System.Drawing.Color]::Black; $f.Text = "THUMBTEST"
$f.Add_Shown({
  $h = $f.Handle
  if ($layered) { [T]::SetWindowLong($h, -20, [T]::GetWindowLong($h, -20) -bor 0x80000 -bor 0x20) | Out-Null; [T]::SetLayeredWindowAttributes($h, 0, 255, 2) | Out-Null }
  $th = [IntPtr]::Zero
  $hr = [T]::DwmRegisterThumbnail($h, [IntPtr][Convert]::ToInt64($src, 16), [ref]$th)
  $p = New-Object T+PROPS; $p.flags = 0x1 -bor 0x4 -bor 0x8 -bor 0x10; $p.dest.L = 0; $p.dest.T = 0; $p.dest.R = 900; $p.dest.B = 700; $p.opacity = 255; $p.visible = 1; $p.srcClientOnly = 0
  $hr2 = [T]::DwmUpdateThumbnailProperties($th, [ref]$p)
  Set-Content "$env:TEMP\thumb.txt" "register=$hr update=$hr2"
})
$t = New-Object System.Windows.Forms.Timer; $t.Interval = 9000; $t.Add_Tick({ $f.Close() }); $t.Start()
[System.Windows.Forms.Application]::Run($f)
