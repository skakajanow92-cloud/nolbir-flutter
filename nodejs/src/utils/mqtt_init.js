const fs = require('fs');

class MQTTManager {
  constructor() {
    const configPath = process.env.MQTT_CONFIG_PATH || 'C:/Users/User/Desktop/nolbir-flutter/shared/registry/mosquitto/topics.json';
    this.config = JSON.parse(fs.readFileSync(configPath, 'utf8'));
  }

  // Ayrı bağlantı açmaz; db.js'teki fastify.mqtt istemcisini kullanır
  async initialize(fastify) {
    const client = fastify.mqtt;
    if (!client) throw new Error('MQTT istemcisi yok (db.js)');
    if (!client.connected) {
      await new Promise((resolve, reject) => {
        client.once('connect', resolve);
        client.once('error', reject);
      });
    }
    client.subscribe(this.config.standardTopics);
    client.publish(this.config.lastWill.topic, 'online', { retain: true });
    console.log('✅ MQTT: JSON tabanlı topicler dinleniyor.');
    this.client = client;
    return client;
  }
}
module.exports = new MQTTManager();