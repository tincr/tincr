# tincr

This app adds your Home Assistant device to a tincr network. It joins the
network with an invitation from a node that is in the network already.

## Set up

1. On a node of the network, make an invitation. The node must have an
   `Address` that the Home Assistant device can connect to:

   ```sh
   tinc -n myvpn invite homeassistant
   ```

2. Open the **Configuration** tab of the app.
3. Put the URL that `tinc invite` printed into **Invitation URL**.
4. Put the address of this device in the VPN into **VPN addresses**. Include
   the prefix length of the VPN range, for example `10.20.0.5/24`.
5. Start the app. The **Log** tab shows `Joined as: homeassistant`.

The app uses the invitation one time. You can remove the URL after the
first start.

## Options

| Option | Description |
|---|---|
| **Invitation URL** | The URL from `tinc invite`. Necessary only for the first start. |
| **VPN addresses** | The addresses that the app gives to the VPN interface when it starts. |
| **Log level** | `info`, `debug` or `trace`. |

If the invitation gives this device no `Subnet`, the app announces each of
the **VPN addresses** as a `Subnet` when it joins. A change of the addresses
after that does not change the announced `Subnet`.

## Network

The app uses the network of the host. Other nodes connect to TCP and UDP
port 655 of the Home Assistant device. tincr can usually connect through a
home router without a port forward.

## Backups

The private key of this node is in the data of the app. A backup of the app
contains this key. Keep such backups private.

## Start again

To join a different network, or to join again with a new key, uninstall the
app with the option to remove its data. Then install it again.
