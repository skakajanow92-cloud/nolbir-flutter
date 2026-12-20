async function devRoutes(fastify, options) {
  // KRİTİK KONTROL: Sadece development modunda çalışır
  if (process.env.NODE_ENV !== 'development') {
    return;
  }

  fastify.get('/dev/reset', async (request, reply) => {
    try {
      const devService = require('../services/dev_service')(fastify);
      const report = await devService.resetAll();
      
      return {
        status: 'SUCCESS',
        message: 'Nolbir Ekosistemi Sıfırlandı',
        report
      };
    } catch (err) {
      reply.status(500).send({ status: 'ERROR', error: err.message });
    }
  });
}

module.exports = devRoutes;