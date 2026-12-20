const fs = require('fs');
require('dotenv').config();

class RabbitMQManager {
  constructor() {
    this.isInitialized = false;
    const configPath = process.env.RABBITMQ_CONFIG_PATH || 'C:/Users/User/Desktop/nolbir-flutter/shared/registry/rabbitmq/queues.json';
    this.config = JSON.parse(fs.readFileSync(configPath, 'utf8'));
    this.exchanges = this.config.exchanges || [];
  }

  async initialize(fastify) {
    if (this.isInitialized) return;
    if (!fastify.rabbit) throw new Error('RabbitMQ bağlantısı yok (db.js adım 6 başarısız oldu)');
    this.channel = fastify.rabbit.channel;

    try {
      console.log('🐇 RabbitMQ exchange ve kuyruk yapılandırmaları kuruluyor...');

      // 1. Exchange'leri tanımla
      for (const ex of this.exchanges) {
        await this.channel.assertExchange(ex.name, ex.type, { durable: ex.durable !== false });
      }

      // 2. targets (Veritabanı senkronizasyon kuyrukları: mongodb, neo4j, redis, influxdb)
      if (this.config.targets && this.config.perTarget) {
        const { queue: qTemplate, retryQueue: rTemplate, dlq: dlqTemplate } = this.config.perTarget;

        for (const target of this.config.targets) {
          // Dinamik yer değiştirme: <t> yerine target adı (örn: mongodb) yazılır
          const targetName = target.toLowerCase();

          // A. Ana Hedef Kuyruğu
          const mainQueueName = qTemplate.name.replace('<t>', targetName);
          const mainArgs = {};
          if (qTemplate.args) {
            for (const [k, v] of Object.entries(qTemplate.args)) {
              mainArgs[k] = typeof v === 'string' ? v.replace('<t>', targetName) : v;
            }
          }
          await this.channel.assertQueue(mainQueueName, { durable: qTemplate.durable, arguments: mainArgs });

          if (qTemplate.binding) {
            const bindingExchange = qTemplate.binding.exchange;
            const bindingKey = qTemplate.binding.routingKey.replace('<t>', targetName);
            await this.channel.bindQueue(mainQueueName, bindingExchange, bindingKey);
          }

          // B. Retry Kuyruğu
          if (rTemplate) {
            const retryQueueName = rTemplate.name.replace('<t>', targetName);
            const retryArgs = {};
            if (rTemplate.args) {
              for (const [k, v] of Object.entries(rTemplate.args)) {
                retryArgs[k] = typeof v === 'string' ? v.replace('<t>', targetName) : v;
              }
            }
            await this.channel.assertQueue(retryQueueName, { durable: rTemplate.durable, arguments: retryArgs });

            if (rTemplate.binding) {
              const rBindingEx = rTemplate.binding.exchange;
              const rBindingKey = rTemplate.binding.routingKey.replace('<t>', targetName);
              await this.channel.bindQueue(retryQueueName, rBindingEx, rBindingKey);
            }
          }

          // C. DLQ (Dead Letter Queue)
          if (dlqTemplate) {
            const dlqName = dlqTemplate.name.replace('<t>', targetName);
            await this.channel.assertQueue(dlqName, { durable: dlqTemplate.durable, arguments: dlqTemplate.args || {} });
          }
        }
      }

      // 3. workTargets (Özel iş kuyrukları: media_scan, media_transcode, ai_analysis vb.)
      if (this.config.workTargets && this.config.perWorkTarget) {
        const { queue: wQueueTemplate, retryQueue: wRetryTemplate, dlq: wDlqTemplate } = this.config.perWorkTarget;

        for (const workTarget of this.config.workTargets) {
          const workName = workTarget.name; // Örn: media_scan

          // A. Ana İş Kuyruğu
          const workQueueName = wQueueTemplate.name.replace('<w>', workName);
          const workArgs = {};
          if (wQueueTemplate.args) {
            for (const [k, v] of Object.entries(wQueueTemplate.args)) {
              workArgs[k] = typeof v === 'string' ? v.replace('<w>', workName) : v;
            }
          }
          await this.channel.assertQueue(workQueueName, { durable: wQueueTemplate.durable, arguments: workArgs });

          // Binding işlemleri (Tek binding veya çoklu bindings dizisi olabilir)
          const bindingEx = wQueueTemplate.binding.exchange;
          const bindings = workTarget.bindings || [workTarget.binding];
          for (const bKeyTemplate of bindings) {
            const bindingKey = bKeyTemplate.replace('<w>', workName);
            await this.channel.bindQueue(workQueueName, bindingEx, bindingKey);
          }

          // B. İş Retry Kuyruğu
          if (wRetryTemplate) {
            const wRetryQueueName = wRetryTemplate.name.replace('<w>', workName);
            const wRetryArgs = {};
            if (wRetryTemplate.args) {
              for (const [k, v] of Object.entries(wRetryTemplate.args)) {
                wRetryArgs[k] = typeof v === 'string' ? v.replace('<w>', workName) : v;
              }
            }
            await this.channel.assertQueue(wRetryQueueName, { durable: wRetryTemplate.durable, arguments: wRetryArgs });

            if (wRetryTemplate.binding) {
              const wrBindingEx = wRetryTemplate.binding.exchange;
              const wrBindingKey = wRetryTemplate.binding.routingKey.replace('<w>', workName);
              await this.channel.bindQueue(wRetryQueueName, wrBindingEx, wrBindingKey);
            }
          }

          // C. İş DLQ
          if (wDlqTemplate) {
            const wDlqName = wDlqTemplate.name.replace('<w>', workName);
            await this.channel.assertQueue(wDlqName, { durable: wDlqTemplate.durable, arguments: wDlqTemplate.args || {} });
          }
        }
      }

      this.isInitialized = true;
      console.log('✅ RabbitMQ: Yeni JSON şablon yapısına göre tüm exchange, kuyruk ve DLQ/Retry mekanizmaları başarıyla kuruldu.');
    } catch (err) {
      console.error('❌ RabbitMQ başlatma hatası:', err);
      throw err;
    }
  }
}

module.exports = new RabbitMQManager();