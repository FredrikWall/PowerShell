using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
using System.Xml;

namespace Troubleshooting
{
    public class WifiProfile
    {
        public string Name { get; set; }
        public string Source { get; set; }
        public string Ssid { get; set; }
        public string ConnectionMode { get; set; }
        public string ConnectionType { get; set; }
        public string Authentication { get; set; }
        public string Encryption { get; set; }
        public string HiddenNetwork { get; set; }
        public string Error { get; set; }
    }

    public class WifiInterface
    {
        public string Id { get; set; }
        public string Description { get; set; }
        public string State { get; set; }
        public string ConnectedProfile { get; set; }
        public string ConnectedSsid { get; set; }
        public string Bssid { get; set; }
        public uint? SignalPercent { get; set; }
        public uint? ReceiveRateKbps { get; set; }
        public uint? TransmitRateKbps { get; set; }
        public string Error { get; set; }
        public List<WifiProfile> Profiles { get; set; }
    }

    public static class WifiReader
    {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct InterfaceInfo
        {
            public Guid Id;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string Description;
            public int State;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct ProfileInfo
        {
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string Name;
            public uint Flags;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct Ssid
        {
            public uint Length;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 32)] public byte[] Bytes;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct Association
        {
            public Ssid Ssid;
            public int BssType;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 6)] public byte[] Bssid;
            public int PhyType;
            public uint PhyIndex;
            public uint Signal;
            public uint RxRate;
            public uint TxRate;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct Connection
        {
            public int State;
            public int Mode;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string ProfileName;
            public Association Association;
        }

        [DllImport("wlanapi.dll")]
        private static extern uint WlanOpenHandle(uint version, IntPtr reserved, out uint negotiated, out IntPtr handle);
        [DllImport("wlanapi.dll")]
        private static extern uint WlanCloseHandle(IntPtr handle, IntPtr reserved);
        [DllImport("wlanapi.dll")]
        private static extern uint WlanEnumInterfaces(IntPtr handle, IntPtr reserved, out IntPtr list);
        [DllImport("wlanapi.dll")]
        private static extern uint WlanGetProfileList(IntPtr handle, ref Guid id, IntPtr reserved, out IntPtr list);
        [DllImport("wlanapi.dll", CharSet = CharSet.Unicode)]
        private static extern uint WlanGetProfile(IntPtr handle, ref Guid id, string name, IntPtr reserved, out IntPtr xml, ref uint flags, out uint access);
        [DllImport("wlanapi.dll")]
        private static extern uint WlanQueryInterface(IntPtr handle, ref Guid id, int opcode, IntPtr reserved, out uint size, out IntPtr data, out int valueType);
        [DllImport("wlanapi.dll")]
        private static extern void WlanFreeMemory(IntPtr memory);

        private static void Check(uint code)
        {
            if (code != 0) throw new Win32Exception((int)code);
        }

        private static string Element(XmlDocument document, string path)
        {
            XmlNode node = document.SelectSingleNode(path);
            return node == null ? null : node.InnerText;
        }

        private static WifiProfile ReadProfile(IntPtr handle, Guid id, ProfileInfo info)
        {
            var profile = new WifiProfile {
                Name = info.Name,
                Source = (info.Flags & 1) != 0 ? "GroupPolicy" : (info.Flags & 2) != 0 ? "User" : "AllUsers"
            };
            IntPtr xml = IntPtr.Zero;
            try
            {
                uint flags = 0, access;
                Check(WlanGetProfile(handle, ref id, info.Name, IntPtr.Zero, out xml, ref flags, out access));
                var doc = new XmlDocument { XmlResolver = null };
                doc.LoadXml(Marshal.PtrToStringUni(xml));
                profile.Ssid = Element(doc, "/*[local-name()='WLANProfile']/*[local-name()='SSIDConfig']/*[local-name()='SSID']/*[local-name()='name']");
                profile.HiddenNetwork = Element(doc, "/*[local-name()='WLANProfile']/*[local-name()='SSIDConfig']/*[local-name()='nonBroadcast']");
                profile.ConnectionMode = Element(doc, "/*[local-name()='WLANProfile']/*[local-name()='connectionMode']");
                profile.ConnectionType = Element(doc, "/*[local-name()='WLANProfile']/*[local-name()='connectionType']");
                profile.Authentication = Element(doc, "/*[local-name()='WLANProfile']/*[local-name()='MSM']/*[local-name()='security']/*[local-name()='authEncryption']/*[local-name()='authentication']");
                profile.Encryption = Element(doc, "/*[local-name()='WLANProfile']/*[local-name()='MSM']/*[local-name()='security']/*[local-name()='authEncryption']/*[local-name()='encryption']");
            }
            catch (Exception ex) { profile.Error = ex.Message; }
            finally { if (xml != IntPtr.Zero) WlanFreeMemory(xml); }
            return profile;
        }

        public static WifiInterface[] Read()
        {
            uint version;
            IntPtr handle;
            Check(WlanOpenHandle(2, IntPtr.Zero, out version, out handle));
            try
            {
                IntPtr list = IntPtr.Zero;
                try
                {
                    Check(WlanEnumInterfaces(handle, IntPtr.Zero, out list));
                    int count = Marshal.ReadInt32(list);
                    var result = new List<WifiInterface>();
                    for (int i = 0; i < count; i++)
                    {
                        var info = (InterfaceInfo)Marshal.PtrToStructure(IntPtr.Add(list, 8 + i * Marshal.SizeOf(typeof(InterfaceInfo))), typeof(InterfaceInfo));
                        var adapter = new WifiInterface {
                            Id = info.Id.ToString(), Description = info.Description,
                            State = ((InterfaceState)info.State).ToString(), Profiles = new List<WifiProfile>()
                        };
                        IntPtr profiles = IntPtr.Zero;
                        try
                        {
                            Check(WlanGetProfileList(handle, ref info.Id, IntPtr.Zero, out profiles));
                            int profileCount = Marshal.ReadInt32(profiles);
                            for (int j = 0; j < profileCount; j++)
                            {
                                var profile = (ProfileInfo)Marshal.PtrToStructure(IntPtr.Add(profiles, 8 + j * Marshal.SizeOf(typeof(ProfileInfo))), typeof(ProfileInfo));
                                adapter.Profiles.Add(ReadProfile(handle, info.Id, profile));
                            }
                        }
                        catch (Win32Exception ex) { adapter.Error = "Profiles: " + ex.Message; }
                        finally { if (profiles != IntPtr.Zero) WlanFreeMemory(profiles); }

                        if (info.State == 1)
                        {
                            IntPtr data = IntPtr.Zero;
                            try
                            {
                                uint size;
                                int type;
                                Check(WlanQueryInterface(handle, ref info.Id, 7, IntPtr.Zero, out size, out data, out type));
                                var connection = (Connection)Marshal.PtrToStructure(data, typeof(Connection));
                                var ssid = connection.Association.Ssid;
                                adapter.ConnectedProfile = connection.ProfileName;
                                adapter.ConnectedSsid = Encoding.UTF8.GetString(ssid.Bytes, 0, (int)Math.Min(ssid.Length, 32));
                                adapter.Bssid = BitConverter.ToString(connection.Association.Bssid).Replace("-", ":");
                                adapter.SignalPercent = connection.Association.Signal;
                                adapter.ReceiveRateKbps = connection.Association.RxRate;
                                adapter.TransmitRateKbps = connection.Association.TxRate;
                            }
                            catch (Win32Exception ex) { adapter.Error = (adapter.Error == null ? "" : adapter.Error + "; ") + "Connection: " + ex.Message; }
                            finally { if (data != IntPtr.Zero) WlanFreeMemory(data); }
                        }
                        result.Add(adapter);
                    }
                    return result.ToArray();
                }
                finally { if (list != IntPtr.Zero) WlanFreeMemory(list); }
            }
            finally { WlanCloseHandle(handle, IntPtr.Zero); }
        }

        private enum InterfaceState
        {
            NotReady, Connected, AdHocNetworkFormed, Disconnecting, Disconnected,
            Associating, Discovering, Authenticating
        }
    }
}
