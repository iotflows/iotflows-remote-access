/**
 * Copyright 2019-2022 IoTFlows Inc. All rights reserved.
 * 
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 * 
 * http://www.apache.org/licenses/LICENSE-2.0
 * 
 * Unless required by applicable laconsole.w or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 * 
 **/

var http = require('http');
var express = require("express");
var fs = require("fs");
var path = require("path");
const { exec, spawn } = require("child_process");

class iotflows_managed_nodered {
            
    constructor(username, password) 
    {                 
        var self = this; 
        self.username = username;
        self.password = password;
        self.authHeader = {'Authorization': 'Basic ' + Buffer.from(username + ":" + password).toString("base64")}
        self.homeDir = require('os').homedir();
        self.RED = require("node-red");

        // Create the base settings
        self.iotflowsSettings = 
        {    
            uiPort: process.env.PORT || 2020,
            uiHost: "::",
            mqttReconnectTime: 15000,
            serialReconnectTime: 15000,
            debugMaxLength: 1000,
            userDir: self.prepareUserDir(),
            functionGlobalContext: {
                os:require('os')                
            },    
            logging: {        
                console: {
                    level: "info",            
                    metrics: false,            
                    audit: false
                }
            },    
            editorTheme: {
                projects: {            
                    enabled: false
                }
            }
        }
        
        // Grab current settings of Node-RED if exists
        if(!fs.existsSync(self.homeDir + "/.node-red"))
        {
            fs.mkdirSync(self.homeDir + "/.node-red");
        }

        try 
        {
            self.currentSettings = require(self.homeDir + "/.node-red/settings.js")  
            try {delete self.currentSettings.adminAuth} catch(e){}
            try {delete self.currentSettings.httpNodeAuth} catch(e){}
            try {delete self.currentSettings.httpStaticAuth} catch(e){}                
        }
        catch(e){}        
    }

    async start()
    {
        try{
            var self = this;
            // Read cloud settings 
            let cloudSettings = {}
            await fetch(`https://api.iotflows.com/v1/devices/${self.username}/nodered/settings`, {
                headers: self.authHeader
            })
            .then(res => res.json())
            .then(json => {                    
                if(json && json.data){
                    cloudSettings = json.data.nodered_settings || {}                
                }else{
                    cloudSettings = {}
                }   
            });     
            
            // Merge settings
            self.mergedSettings = {
                ...self.iotflowsSettings,
                ...self.currentSettings,    
                ...cloudSettings
            };       
            
            // IMPORTANT! COPY this object with no reference
            self.mergedSettings = JSON.parse(JSON.stringify(self.mergedSettings));

            // Make sure Node-RED is not running
            self.bash('sudo systemctl stop nodered.service');
            self.bash('sudo systemctl disable nodered.service');            
            
            self.startServer();    
        }        
        catch(e)
        {
            console.error(e)
        }
    }

    startServer()
    {
        var self = this;

        // Create an Express app
        this.app = express();

        // Add a simple route for static content served from 'public'
        this.app.use("/", express.static("public"));

        // Create a server
        this.server = http.createServer(self.app);

        // Node-RED's own launcher (red.js) normalizes these settings, but embedding skips it
        self.normalizeSettings(self.mergedSettings);

        // Serve httpStatic folders, as Node-RED's launcher does
        if (self.mergedSettings.httpStatic) {
            self.mergedSettings.httpStatic.forEach(sp => self.app.use(sp.root, express.static(sp.path)));
        }

        // Initialise the runtime with a server and settings
        this.RED.init(self.server, self.mergedSettings);

        // Serve the editor UI from /red
        if (self.mergedSettings.httpAdminRoot !== false)
            this.app.use(self.mergedSettings.httpAdminRoot, this.RED.httpAdmin);

        // Serve the http nodes UI from /api
        if (self.mergedSettings.httpNodeRoot !== false)
            this.app.use(self.mergedSettings.httpNodeRoot, this.RED.httpNode);

        self.server.listen(self.mergedSettings.uiPort);
        // self.server.listen(2020);

        // Start the runtime
        this.RED.start();
    }

    // Keep Node-RED's userDir (flows, credentials, installed nodes) outside the npm package,
    // so reinstalling or updating the package doesn't wipe it
    prepareUserDir()
    {
        const userDir = "/etc/iotflows-remote-access/node-red/";
        const legacyDir = path.join(__dirname, ".node-red");
        try
        {
            if (!fs.existsSync(userDir))
            {
                fs.mkdirSync(userDir, { recursive: true, mode: 0o700 });
                // Move flows from the old location inside the package, if there are any
                if (fs.existsSync(legacyDir) && fs.readdirSync(legacyDir).some(f => /^flows.*\.json$/.test(f)))
                {
                    fs.cpSync(legacyDir, userDir, { recursive: true });
                    console.log(`Migrated Node-RED data from ${legacyDir} to ${userDir}`);
                }
            }
            return userDir;
        }
        catch(e)
        {
            console.error(`Cannot use ${userDir} for Node-RED, falling back to ${legacyDir}:`, e.message);
            return legacyDir + "/";
        }
    }

    // Same normalization as node-red/red.js: resolve httpRoot into httpAdminRoot/httpNodeRoot
    // and turn httpStatic (a string in older settings) into [{path, root}]
    normalizeSettings(settings)
    {
        const formatRoot = root => {
            if (root[0] != "/") root = "/" + root;
            if (root.slice(-1) != "/") root = root + "/";
            return root;
        }

        if (settings.httpRoot === false) {
            settings.httpAdminRoot = false;
            settings.httpNodeRoot = false;
        }
        if (settings.httpAdminRoot !== false) {
            settings.httpAdminRoot = formatRoot(settings.httpAdminRoot || settings.httpRoot || "/");
        }
        if (settings.httpNodeRoot !== false) {
            settings.httpNodeRoot = formatRoot(settings.httpNodeRoot || settings.httpRoot || "/");
        }
        delete settings.httpRoot;

        if (settings.httpStatic) {
            settings.httpStaticRoot = formatRoot(settings.httpStaticRoot || "/");
            const statics = Array.isArray(settings.httpStatic) ? settings.httpStatic : [settings.httpStatic];
            const sanitised = [];
            for (let sp of statics) {
                if (typeof sp === "string") sp = { path: sp, root: "" };
                else if (!sp || typeof sp !== "object" || !sp.path) continue;
                sp.root = formatRoot(path.posix.join(settings.httpStaticRoot, formatRoot(sp.root || "/")));
                sanitised.push(sp);
            }
            settings.httpStatic = sanitised.length ? sanitised : false;
        }
    }

    async restart()
    {
        try{
            var self = this;     
                   
            await self.server.close();            
                                    
            await self.RED.stop();
            
            self.start();                                               
        }
        catch(e){
            console.error(e)
        }
        
    }

    // Execute a bash command
    bash(command) 
    {        
        exec(command, (error, stdout, stderr) => {
            if (error) {
                // console.log(`error: ${error.message}`); 
                return;
            }
            if (stderr) {
                // console.log(`stderr: ${stderr}`);
                return;
            }
            // console.log(`stdout: ${stdout}`);
        });    
    }
    
}

module.exports = iotflows_managed_nodered





