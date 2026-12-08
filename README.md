# IoTFlows Remote Access

https://iotflows.com

IoTFlow Remote Access Agent for remote SSH and remote Node-RED for IoT gateways.

By installing this application on your device, you can: 
1. Remotely SSH to your device 
2. Remotely access [Node-RED](https://nodered.org/), a flow-based development tool, running on your device
3. Utilize IoTFlows Node-RED nodes: 
   1. Data Streams: for secure real-time communication to the cloud (MQTTS/WebSockets)
   2. Alert Channels: for alerts and notifications (SMS/Email)
   3. Actions: to define a function that can be called with REST API / MQTTS commands from the cloud
4. Remotely deploy and manage Docker containers

![IoTFlows-Remote-Access: Managed remote SSH and remote Node-RED for IoT gateways.](/images/iotflows-console.png)
![IoTFlows-Remote-Access: Managed remote SSH and remote Node-RED for IoT gateways.](/images/remote-nodered.png)


Check out https://docs.iotflows.com for full instructions on getting started.

## Quick Start

1. Generate a Remote Connection Access Key for your device in [IoTFlows Console](https://console.iotflows.com) and run the following commands on your IoT device 
2. Run the following command on your IoT device:

I) For Debian-Based Operating System (e.g. Ubuntu, MX Linux. Linux Mint Desktop, Raspberry Pi OS):
`bash <(curl -s https://cdn.iotflows.com/update-nodejs-and-iotflows-remote-access-v5.sh) --username=xxxx --password=yyyy --confirm-install`

II) For Other Operating Systems:
- Install [Node.js](https://nodejs.org/en/) 22.9 or later (Node.js 24 LTS recommended)
- Install IoTFlows Remote Access: `sudo npm install -g @iotflows/iotflows-remote-access`
- Connect the agent to the cloud: `sudo iotflows-remote-access username=xxxx password=yyyy command=reset_credentials`

3. In the Remote Connections tab in the console, create and enable Remote SSH or Remote Node-RED and follow the instructions to connect to your device. The default credentials for remote Node-RED are `admin` and `password`.

## Installation
### Prerequisites
To install IoTFlows Remote Access, you will need [Node.js](https://nodejs.org/en/download/) 22.9 or later (required by Node-RED 5). Node.js 24 LTS is recommended. Older distro packages (`apt install nodejs`) are usually too old; use [NodeSource](https://github.com/nodesource/distributions) or the installer script above instead.
- If your operating system supports apt:
`sudo apt update`
`sudo apt install npm`
`sudo apt install nodejs`

- [Windows Installer](https://nodejs.org/en/#home-downloadhead)

### IoTFlows Console Setup
1. Create an account in [IoTFlows Console](https://console.iotflows.com).
2. Add a device and generate a device remote client username and password.

### IoT Device Setup
1. Run the following commands on your device:   
    * `sudo npm install -g @iotflows/iotflows-remote-access`
    * `sudo iotflows-remote-access username=xxxx password=yyyy command=reset_credentials`
2. Enter the remote access credentials (username and password)
3. In IoTFlows Console, create a Remote Connection for Node-RED or SSH and follow the instructions to remotely access your device. 
4. After rebooting your device, IoTFlow Remote Access will auto start on boot.
    * To stop the service:
    `sudo systemctl stop iotflows-remote-access.service`

    * To start the service:
    `sudo systemctl start iotflows-remote-access.service`

    * To disable the service:
    `sudo systemctl disable iotflows-remote-access.service`

## Updating
On Debian-based systems, run the same installer script as in the Quick Start. It stops the service, backs up your Node-RED flows, installs Node.js if needed, installs the latest IoTFlows Remote Access and restarts the agent:

`bash <(curl -s https://cdn.iotflows.com/update-nodejs-and-iotflows-remote-access-v5.sh) --username=xxxx --password=yyyy --confirm-install`

On other systems, run `sudo npm install -g @iotflows/iotflows-remote-access` again.

## Node-RED Data
From version 3.0.1, Node-RED keeps its flows, credentials and nodes installed from the palette in `/etc/iotflows-remote-access/node-red/`, outside the npm package, so updates don't remove them.

| Path | Contents |
| --- | --- |
| `/etc/iotflows-remote-access/node-red/flows.json` | Your flows |
| `/etc/iotflows-remote-access/node-red/flows_cred.json` | Encrypted credentials used by your flows |
| `/etc/iotflows-remote-access/node-red/node_modules/` | Nodes installed from the palette |
| `/etc/iotflows-remote-access/backups/` | Flow backups made by the installer script (the 10 newest are kept) |

Older versions kept this data inside the npm package (`<npm root -g>/@iotflows/iotflows-remote-access/.node-red/`). On first start, version 3.0.1 or later copies it to the new location automatically.

> **Note:** Updating from a version before 3.0.1 with `npm install -g` or with older installer scripts (before v5) deletes the Node-RED flows. Back them up first:
> `sudo cp -a "$(npm root -g)/@iotflows/iotflows-remote-access/.node-red" ~/node-red-backup`

### Restoring a backup
```
sudo systemctl stop iotflows-remote-access.service
sudo tar -xzf /etc/iotflows-remote-access/backups/<backup-file>.tar.gz -C /etc/iotflows-remote-access/node-red/
sudo systemctl start iotflows-remote-access.service
```