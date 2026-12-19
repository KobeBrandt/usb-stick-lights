using System;
using System.Runtime.InteropServices;

/// <summary>Decodes any audio file Windows supports to mono samples, using Media Foundation.</summary>
public static class AudioDecoder
{
    private const int MfVersion = 0x00020070;
    private const int FirstAudioStream = unchecked((int)0xFFFFFFFD);
    private const int AllStreams = unchecked((int)0xFFFFFFFE);
    private const int EndOfStream = 0x2;

    private static Guid majorTypeKey = new Guid("48eba18e-f8c9-4687-bf11-0a74c9f96a8f");
    private static Guid subtypeKey = new Guid("f7e34c9a-42e8-4714-b74b-cb29d72c35e5");
    private static Guid channelsKey = new Guid("37e48bf5-645e-4c5b-89de-ada9e29b696a");
    private static Guid sampleRateKey = new Guid("5faeeae7-0290-4c31-9e8a-c534f68d9dba");
    private static Guid audioType = new Guid("73647561-0000-0010-8000-00AA00389B71");
    private static Guid floatType = new Guid("00000003-0000-0010-8000-00AA00389B71");

    [DllImport("mfplat.dll", PreserveSig = false)]
    private static extern void MFStartup(int version, int flags);
    [DllImport("mfplat.dll", PreserveSig = false)]
    private static extern void MFShutdown();
    [DllImport("mfplat.dll", PreserveSig = false)]
    private static extern void MFCreateMediaType(out IMFMediaType type);
    [DllImport("mfreadwrite.dll", PreserveSig = false, CharSet = CharSet.Unicode)]
    private static extern void MFCreateSourceReaderFromURL(string url, IntPtr attributes, out IMFSourceReader reader);

    /// <summary>Calls <paramref name="onSample"/> for every mono sample.</summary>
    /// <param name="onFormat">Receives the sample rate before the first sample.</param>
    public static void Decode(string path, Action<int> onFormat, Action<float> onSample)
    {
        MFStartup(MfVersion, 0);
        IMFSourceReader reader = null;
        try
        {
            MFCreateSourceReaderFromURL(path, IntPtr.Zero, out reader);
            int channels = SelectFloatAudio(reader, onFormat);
            ReadAll(reader, channels, onSample);
        }
        finally
        {
            if (reader != null) { Marshal.ReleaseComObject(reader); }
            MFShutdown();
        }
    }

    private static int SelectFloatAudio(IMFSourceReader reader, Action<int> onFormat)
    {
        IMFMediaType wanted;
        MFCreateMediaType(out wanted);
        wanted.SetGUID(ref majorTypeKey, ref audioType);
        wanted.SetGUID(ref subtypeKey, ref floatType);
        reader.SetStreamSelection(AllStreams, false);
        reader.SetStreamSelection(FirstAudioStream, true);
        reader.SetCurrentMediaType(FirstAudioStream, IntPtr.Zero, wanted);
        IMFMediaType actual;
        reader.GetCurrentMediaType(FirstAudioStream, out actual);
        int channels, rate;
        actual.GetUINT32(ref channelsKey, out channels);
        actual.GetUINT32(ref sampleRateKey, out rate);
        Marshal.ReleaseComObject(wanted);
        Marshal.ReleaseComObject(actual);
        onFormat(rate);
        return channels;
    }

    private static void ReadAll(IMFSourceReader reader, int channels, Action<float> onSample)
    {
        int flags = 0;
        while ((flags & EndOfStream) == 0)
        {
            int streamIndex;
            long timestamp;
            IMFSample sample;
            reader.ReadSample(FirstAudioStream, 0, out streamIndex, out flags, out timestamp, out sample);
            if (sample == null) { continue; }
            try { MixToMono(CopyData(sample), channels, onSample); }
            finally { Marshal.ReleaseComObject(sample); }
        }
    }

    private static float[] CopyData(IMFSample sample)
    {
        IMFMediaBuffer buffer;
        sample.ConvertToContiguousBuffer(out buffer);
        try
        {
            IntPtr data;
            int maxLength, length;
            buffer.Lock(out data, out maxLength, out length);
            float[] values = new float[length / sizeof(float)];
            Marshal.Copy(data, values, 0, values.Length);
            buffer.Unlock();
            return values;
        }
        finally { Marshal.ReleaseComObject(buffer); }
    }

    private static void MixToMono(float[] values, int channels, Action<float> onSample)
    {
        for (int i = 0; i + channels <= values.Length; i += channels)
        {
            float sum = 0;
            for (int c = 0; c < channels; c++) { sum += values[i + c]; }
            onSample(sum / channels);
        }
    }

    // COM interfaces list every method up to the last one used, because the order defines the call table.
    [ComImport, Guid("44ae0fa8-ea31-4109-8d2e-4cae4997c555"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMFMediaType
    {
        void GetItem(); void GetItemType(); void CompareItem(); void Compare();
        void GetUINT32(ref Guid key, out int value);
        void GetUINT64(); void GetDouble(); void GetGUID(); void GetStringLength(); void GetString();
        void GetAllocatedString(); void GetBlobSize(); void GetBlob(); void GetAllocatedBlob(); void GetUnknown();
        void SetItem(); void DeleteItem(); void DeleteAllItems(); void SetUINT32(); void SetUINT64(); void SetDouble();
        void SetGUID(ref Guid key, ref Guid value);
    }

    [ComImport, Guid("c40a00f2-b93a-4d80-ae8c-5a1c634f58e4"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMFSample
    {
        void GetItem(); void GetItemType(); void CompareItem(); void Compare(); void GetUINT32();
        void GetUINT64(); void GetDouble(); void GetGUID(); void GetStringLength(); void GetString();
        void GetAllocatedString(); void GetBlobSize(); void GetBlob(); void GetAllocatedBlob(); void GetUnknown();
        void SetItem(); void DeleteItem(); void DeleteAllItems(); void SetUINT32(); void SetUINT64(); void SetDouble();
        void SetGUID(); void SetString(); void SetBlob(); void SetUnknown(); void LockStore(); void UnlockStore();
        void GetCount(); void GetItemByIndex(); void CopyAllItems();
        void GetSampleFlags(); void SetSampleFlags(); void GetSampleTime(); void SetSampleTime();
        void GetSampleDuration(); void SetSampleDuration(); void GetBufferCount(); void GetBufferByIndex();
        void ConvertToContiguousBuffer(out IMFMediaBuffer buffer);
    }

    [ComImport, Guid("045FA593-8799-42b8-BC8D-8968C6453507"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMFMediaBuffer
    {
        void Lock(out IntPtr data, out int maxLength, out int currentLength);
        void Unlock();
    }

    [ComImport, Guid("70ae66f2-c809-4e4f-8915-bdcb406b7993"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMFSourceReader
    {
        void GetStreamSelection();
        void SetStreamSelection(int stream, [MarshalAs(UnmanagedType.Bool)] bool selected);
        void GetNativeMediaType();
        void GetCurrentMediaType(int stream, out IMFMediaType type);
        void SetCurrentMediaType(int stream, IntPtr reserved, IMFMediaType type);
        void SetCurrentPosition();
        void ReadSample(int stream, int controlFlags, out int actualStream, out int flags, out long timestamp,
            out IMFSample sample);
    }
}
