// The laptop's Bluetooth side of the pretend sensor: a pipe between fake_sensor.py and the air.
// Out: READY, SUBSCRIBERS n, LOGIN hex, SENT status, ERROR text. In: one notification per line, in hex.
//
// The IDs are the lab's own. They must never be a real Libre's (FDE3): the lab app looks only for
// these, so it cannot reach for the sensor somebody is wearing.
using System;
using System.Linq;
using System.Threading.Tasks;
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.GenericAttributeProfile;
using Windows.Foundation;
using Windows.Storage.Streams;

static class Radio
{
    static readonly Guid Service = new Guid("8f0b1a50-6c1e-4c57-9d3a-51a9c0de0001");
    static readonly Guid Write = new Guid("8f0b1a50-6c1e-4c57-9d3a-51a9c0de0002");
    static readonly Guid Notify = new Guid("8f0b1a50-6c1e-4c57-9d3a-51a9c0de0003");

    static void Say(string line) { lock (Console.Out) { Console.WriteLine(line); Console.Out.Flush(); } }

    // Windows ships this as AsTask(), but its helper library needs the Windows SDK to compile against.
    static Task<T> Wait<T>(IAsyncOperation<T> operation)
    {
        var done = new TaskCompletionSource<T>();
        operation.Completed = (o, status) =>
        {
            if (status == AsyncStatus.Completed) done.TrySetResult(o.GetResults());
            else done.TrySetException(o.ErrorCode ?? new Exception("stopped"));
        };
        return done.Task;
    }

    static int Main()
    {
        try { return Run().GetAwaiter().GetResult(); }
        catch (Exception e) { Say("ERROR " + e.Message.Replace("\r\n", " ")); return 1; }
    }

    static async Task<int> Run()
    {
        var made = await Wait(GattServiceProvider.CreateAsync(Service));
        if (made.Error != BluetoothError.Success) { Say("ERROR Bluetooth: " + made.Error); return 1; }
        var provider = made.ServiceProvider;

        var write = await Wait(provider.Service.CreateCharacteristicAsync(Write, new GattLocalCharacteristicParameters
        {
            CharacteristicProperties = GattCharacteristicProperties.Write,
            WriteProtectionLevel = GattProtectionLevel.Plain
        }));
        var notify = await Wait(provider.Service.CreateCharacteristicAsync(Notify, new GattLocalCharacteristicParameters
        {
            CharacteristicProperties = GattCharacteristicProperties.Notify
        }));
        if (write.Error != BluetoothError.Success || notify.Error != BluetoothError.Success) { Say("ERROR characteristics"); return 1; }

        write.Characteristic.WriteRequested += async (sender, args) =>
        {
            var deferral = args.GetDeferral();
            try
            {
                var request = await Wait(args.GetRequestAsync());
                if (request == null) return;
                var value = new byte[request.Value.Length];
                DataReader.FromBuffer(request.Value).ReadBytes(value);
                Say("LOGIN " + string.Concat(value.Select(b => b.ToString("x2"))));
                if (request.Option == GattWriteOption.WriteWithResponse) request.Respond();
            }
            catch (Exception e) { Say("ERROR write: " + e.Message.Replace("\r\n", " ")); }
            finally { deferral.Complete(); }
        };
        notify.Characteristic.SubscribedClientsChanged += (sender, args) => Say("SUBSCRIBERS " + sender.SubscribedClients.Count);
        provider.AdvertisementStatusChanged += (sender, args) =>
        {
            if (args.Status == GattServiceProviderAdvertisementStatus.Started) Say("READY");
            else Say("ERROR advertising " + args.Status + " " + args.Error);
        };
        provider.StartAdvertising(new GattServiceProviderAdvertisingParameters { IsConnectable = true, IsDiscoverable = true });

        string line;
        while ((line = await Task.Run(() => Console.ReadLine())) != null)
        {
            var hex = line.Trim();
            var bytes = Enumerable.Range(0, hex.Length / 2).Select(i => Convert.ToByte(hex.Substring(i * 2, 2), 16)).ToArray();
            var writer = new DataWriter();
            writer.WriteBytes(bytes);
            var results = await Wait(notify.Characteristic.NotifyValueAsync(writer.DetachBuffer()));
            Say("SENT " + (results.Count == 0 ? "nobody" : results[0].Status.ToString()));
        }
        provider.StopAdvertising();
        return 0;
    }
}
