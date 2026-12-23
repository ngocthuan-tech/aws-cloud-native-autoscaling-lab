// From app/src/checkout: node --require ts-node/register --test test/order-payload.test.cjs
const test = require('node:test');
const assert = require('node:assert/strict');
const { HttpOrdersService } = require('../src/checkout/orders/HttpOrdersService');

test('Checkout sends each product ID and unit cost to Orders, including zero prices', async (t) => {
  const service = new HttpOrdersService('http://orders.invalid');
  const request = t.mock.method(globalThis, 'fetch', async () =>
    Response.json({ id: 'demo-order' }, { status: 201 }),
  );
  const order = await service.create({
    shippingAddress: {},
    items: [
      { id: 'A', price: 125, quantity: 2, totalCost: 250 },
      { id: 'B', price: 0, quantity: 1, totalCost: 0 },
    ],
  });
  assert.equal(order.id, 'demo-order');
  assert.equal(request.mock.callCount(), 1);
  const [url, options] = request.mock.calls[0].arguments;
  assert.equal(url.pathname, '/orders');
  assert.equal(options.method, 'POST');
  const { items } = JSON.parse(options.body);
  assert.deepEqual(items, [
    { productId: 'A', unitCost: 125, quantity: 2, totalCost: 250 },
    { productId: 'B', unitCost: 0, quantity: 1, totalCost: 0 },
  ]);
});
