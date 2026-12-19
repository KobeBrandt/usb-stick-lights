using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Threading;

/// <summary>
/// Drives the activity LED of one USB stick by reading from a temp file.
/// The LED is lit when idle, flickers during constant reads and blips dark on a single read.
/// </summary>
public sealed class StickLight : IDisposable
{
    private const uint AccessReadWriteDelete = 0xC0010000;
    private const uint CreateNew = 1;
    // No buffering + write through + delete on close: skips the Windows cache and cleans up after a crash.
    private const uint FileFlags = 0x20000000 | 0x80000000 | 0x04000000;
    private const uint MemCommitReserve = 0x3000;
    private const uint MemRelease = 0x8000;
    private const uint PageReadWrite = 0x04;
    private const uint BlockSize = 16 * 1024;
    private const int BlockCount = 64;
    private static readonly IntPtr InvalidHandle = new IntPtr(-1);

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern IntPtr CreateFile(string path, uint access, uint share, IntPtr security,
        uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool ReadFile(IntPtr file, IntPtr buffer, uint size, out uint done, IntPtr overlapped);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool WriteFile(IntPtr file, IntPtr buffer, uint size, out uint done, IntPtr overlapped);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetFilePointerEx(IntPtr file, long distance, IntPtr newPosition, uint method);
    [DllImport("kernel32.dll")]
    private static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr VirtualAlloc(IntPtr address, UIntPtr size, uint type, uint protect);
    [DllImport("kernel32.dll")]
    private static extern bool VirtualFree(IntPtr address, UIntPtr size, uint type);

    private readonly ManualResetEvent active = new ManualResetEvent(false);
    private readonly Thread worker;
    private IntPtr file = InvalidHandle;
    private IntPtr buffer = IntPtr.Zero;
    private volatile bool stopping;
    private readonly object sync = new object();
    private bool single;
    private volatile string error;
    private long operations;

    public StickLight(string path)
    {
        try
        {
            OpenFile(path);
            FillFile();
        }
        catch
        {
            ReleaseResources();
            throw;
        }
        worker = new Thread(Run);
        worker.IsBackground = true;
        worker.Start();
    }

    public string Error { get { return error; } }
    public long Operations { get { return Interlocked.Read(ref operations); } }

    /// <summary>Starts or stops constant reads (flicker).</summary>
    public void Set(bool on)
    {
        lock (sync)
        {
            single = false;
            if (on) { active.Set(); } else { active.Reset(); }
        }
    }

    /// <summary>Does one read (a short dark blip).</summary>
    public void Blip()
    {
        lock (sync)
        {
            single = true;
            active.Set();
        }
    }

    public void Dispose()
    {
        if (stopping) { return; }
        stopping = true;
        active.Set();
        worker.Join();
        ReleaseResources();
        active.Dispose();
    }

    private void OpenFile(string path)
    {
        buffer = VirtualAlloc(IntPtr.Zero, new UIntPtr(BlockSize), MemCommitReserve, PageReadWrite);
        if (buffer == IntPtr.Zero) { throw new Win32Exception(); }
        file = CreateFile(path, AccessReadWriteDelete, 0, IntPtr.Zero, CreateNew, FileFlags, IntPtr.Zero);
        if (file == InvalidHandle) { throw new Win32Exception(); }
    }

    private void FillFile()
    {
        for (int block = 0; block < BlockCount; block++) { Transfer(block, true); }
    }

    private void Run()
    {
        try
        {
            for (int block = 0; ; block = (block + 1) % BlockCount)
            {
                active.WaitOne();
                if (stopping) { return; }
                EndBlip();
                Transfer(block, false);
                Interlocked.Increment(ref operations);
            }
        }
        catch (Win32Exception exception)
        {
            error = exception.Message;
        }
    }

    private void EndBlip()
    {
        lock (sync)
        {
            if (single && !stopping) { active.Reset(); }
            single = false;
        }
    }

    private void Transfer(int block, bool write)
    {
        uint done;
        bool ok = SetFilePointerEx(file, (long)block * BlockSize, IntPtr.Zero, 0);
        if (ok)
        {
            ok = write
                ? WriteFile(file, buffer, BlockSize, out done, IntPtr.Zero)
                : ReadFile(file, buffer, BlockSize, out done, IntPtr.Zero);
        }
        if (!ok) { throw new Win32Exception(); }
    }

    private void ReleaseResources()
    {
        if (file != InvalidHandle) { CloseHandle(file); file = InvalidHandle; }
        if (buffer != IntPtr.Zero) { VirtualFree(buffer, UIntPtr.Zero, MemRelease); buffer = IntPtr.Zero; }
    }
}
