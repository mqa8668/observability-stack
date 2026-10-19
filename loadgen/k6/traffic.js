import http from 'k6/http';

const base = __ENV.BASE_URL || 'http://storefront:8080';

// The edge recognises this User-Agent as known-good traffic (WafGoodTrafficBlocked).
export const options = {
  userAgent: 'e2t-k6/1.0',
  scenarios: {
    traffic: {
      executor: 'constant-arrival-rate',
      rate: 5,
      timeUnit: '1s',
      duration: '24h',
      preAllocatedVUs: 10,
      maxVUs: 50,
    },
  },
};

// Optional gift notes on orders (GIFT_NOTES=1), for the false positive walkthrough. The first note trips only PL2 rule 942440.
const giftNotes = __ENV.GIFT_NOTES === '1'
  ? ['Happy birthday -- love, Dad', 'Congratulations on the new job!', 'With thanks from all of us']
  : [];

// Skewed id distribution: a few popular products get most views.
function pickId() {
  return Math.min(200, 1 + Math.floor(Math.pow(Math.random(), 2.5) * 200));
}

export default function () {
  if (Math.random() < 0.85) {
    http.get(`${base}/api/products/${pickId()}`, { tags: { name: 'product' } });
  } else {
    const order = { product_id: pickId(), quantity: 1 };
    if (giftNotes.length > 0) order.gift_note = giftNotes[Math.floor(Math.random() * giftNotes.length)];
    const body = JSON.stringify(order);
    http.post(`${base}/api/orders`, body, { headers: { 'Content-Type': 'application/json' }, tags: { name: 'order' } });
  }
}
