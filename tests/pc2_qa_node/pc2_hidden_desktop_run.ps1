param(
    [Parameter(Mandatory=$true)]
    [string]$ScriptPath,
    [string]$ScriptArgs = '',
    [string]$DesktopName = 'DGExQA_Hidden',
    [string]$LogFile = '',
    [int]$TimeoutSec = 1800
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Stop'

if (-not (Test-Path $ScriptPath)) {
    throw "ScriptPath not found: $ScriptPath"
}

if ([string]::IsNullOrWhiteSpace($LogFile)) {
    $LogFile = Join-Path $env:TEMP ("dgex_hidden_" + (Get-Date -Format 'yyyyMMdd_HHmmss') + '.log')
}
$logDir = Split-Path -Parent $LogFile
if ($logDir -and -not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$errLog = $LogFile + '.err'

$csharp = @'
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

public static class HiddenDesktopRunner {
    private const uint DESKTOP_ALL = 0x000F01FF; // STANDARD_RIGHTS_REQUIRED | DESKTOP_* all
    private const uint CREATE_NO_WINDOW = 0x08000000;
    private const uint STARTF_USESTDHANDLES = 0x00000100;
    private const uint HANDLE_FLAG_INHERIT = 0x00000001;
    private const uint INFINITE = 0xFFFFFFFF;
    private const uint WAIT_TIMEOUT = 0x00000102;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct STARTUPINFO {
        public int cb;
        public string lpReserved;
        public string lpDesktop;
        public string lpTitle;
        public int dwX, dwY, dwXSize, dwYSize;
        public int dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2;
        public IntPtr lpReserved2;
        public IntPtr hStdInput;
        public IntPtr hStdOutput;
        public IntPtr hStdError;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct PROCESS_INFORMATION {
        public IntPtr hProcess;
        public IntPtr hThread;
        public int dwProcessId;
        public int dwThreadId;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct SECURITY_ATTRIBUTES {
        public int nLength;
        public IntPtr lpSecurityDescriptor;
        public int bInheritHandle;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr CreateDesktop(string lpszDesktop, IntPtr lpszDevice, IntPtr pDevmode, uint dwFlags, uint dwDesiredAccess, IntPtr lpsa);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool CloseDesktop(IntPtr hDesktop);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool CreateProcess(
        string lpApplicationName,
        StringBuilder lpCommandLine,
        IntPtr lpProcessAttributes,
        IntPtr lpThreadAttributes,
        bool bInheritHandles,
        uint dwCreationFlags,
        IntPtr lpEnvironment,
        string lpCurrentDirectory,
        ref STARTUPINFO lpStartupInfo,
        out PROCESS_INFORMATION lpProcessInformation);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr CreateFile(
        string lpFileName, uint dwDesiredAccess, uint dwShareMode,
        ref SECURITY_ATTRIBUTES lpSecurityAttributes, uint dwCreationDisposition,
        uint dwFlagsAndAttributes, IntPtr hTemplateFile);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern uint WaitForSingleObject(IntPtr hHandle, uint dwMilliseconds);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetExitCodeProcess(IntPtr hProcess, out uint lpExitCode);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool TerminateProcess(IntPtr hProcess, uint uExitCode);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr hObject);

    public static int Run(string desktopName, string commandLine, string workDir, string outLog, string errLog, int timeoutMs) {
        IntPtr hDesk = CreateDesktop(desktopName, IntPtr.Zero, IntPtr.Zero, 0, DESKTOP_ALL, IntPtr.Zero);
        if (hDesk == IntPtr.Zero) {
            throw new Exception("CreateDesktop failed, win32=" + Marshal.GetLastWin32Error());
        }

        SECURITY_ATTRIBUTES sa = new SECURITY_ATTRIBUTES();
        sa.nLength = Marshal.SizeOf(typeof(SECURITY_ATTRIBUTES));
        sa.bInheritHandle = 1;

        IntPtr hOut = CreateFile(outLog, 0x40000000, 3, ref sa, 2, 0x80, IntPtr.Zero); // GENERIC_WRITE, CREATE_ALWAYS
        IntPtr hErr = CreateFile(errLog, 0x40000000, 3, ref sa, 2, 0x80, IntPtr.Zero);

        PROCESS_INFORMATION pi = new PROCESS_INFORMATION();
        try {
            STARTUPINFO si = new STARTUPINFO();
            si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
            si.lpDesktop = "WinSta0\\" + desktopName;
            si.dwFlags = (int)STARTF_USESTDHANDLES;
            si.hStdOutput = hOut;
            si.hStdError  = hErr;
            si.hStdInput  = IntPtr.Zero;

            StringBuilder cmd = new StringBuilder(commandLine);
            bool ok = CreateProcess(null, cmd, IntPtr.Zero, IntPtr.Zero, true, CREATE_NO_WINDOW, IntPtr.Zero, workDir, ref si, out pi);
            if (!ok) {
                throw new Exception("CreateProcess on hidden desktop failed, win32=" + Marshal.GetLastWin32Error());
            }

            uint waitMs = timeoutMs > 0 ? (uint)timeoutMs : INFINITE;
            uint wr = WaitForSingleObject(pi.hProcess, waitMs);
            if (wr == WAIT_TIMEOUT) {
                TerminateProcess(pi.hProcess, 124);
                return 124;
            }
            uint code = 1;
            GetExitCodeProcess(pi.hProcess, out code);
            return (int)code;
        } finally {
            if (pi.hThread  != IntPtr.Zero) CloseHandle(pi.hThread);
            if (pi.hProcess != IntPtr.Zero) CloseHandle(pi.hProcess);
            if (hOut != IntPtr.Zero && hOut != new IntPtr(-1)) CloseHandle(hOut);
            if (hErr != IntPtr.Zero && hErr != new IntPtr(-1)) CloseHandle(hErr);
            CloseDesktop(hDesk);
        }
    }
}
'@

if (-not ([System.Management.Automation.PSTypeName]'HiddenDesktopRunner').Type) {
    Add-Type -TypeDefinition $csharp -Language CSharp
}

$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$cmdLine = "`"$psExe`" -NoProfile -ExecutionPolicy Bypass -File `"$ScriptPath`""
if (-not [string]::IsNullOrWhiteSpace($ScriptArgs)) {
    $cmdLine += " $ScriptArgs"
}
$workDir = Split-Path -Parent $ScriptPath

Write-Host "[HiddenDesktop] Launching on WinSta0\$DesktopName (zero foreground focus): $cmdLine" -ForegroundColor Cyan
$exitCode = [HiddenDesktopRunner]::Run($DesktopName, $cmdLine, $workDir, $LogFile, $errLog, ($TimeoutSec * 1000))

if (Test-Path $LogFile) {
    $txt = [System.IO.File]::ReadAllText($LogFile, [System.Text.Encoding]::Default)
    if ($txt) { Write-Host $txt }
}
if (Test-Path $errLog) {
    $etxt = [System.IO.File]::ReadAllText($errLog, [System.Text.Encoding]::Default)
    if ($etxt) { Write-Host "[STDERR]`n$etxt" -ForegroundColor Yellow }
}
Write-Host "[HiddenDesktop] Finished exitCode=$exitCode (log=$LogFile)" -ForegroundColor $(if ($exitCode -eq 0) { 'Green' } else { 'Red' })
exit $exitCode
