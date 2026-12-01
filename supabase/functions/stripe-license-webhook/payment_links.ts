const paymentLinks = {
  plink_1TJgcCLAhl5IBJ5kAjGbfWQ1: [
    "single_show",
    "price_1TJfyuLAhl5IBJ5k26IoUbou",
  ],
  plink_1T8AUlLAhl5IBJ5keevfZsgC: [
    "single_show",
    "price_1T8AKQLAhl5IBJ5kFqQUKEtO",
  ],
  plink_1TJgh0LAhl5IBJ5kqxW3kFyG: [
    "four_shows",
    "price_1TJfzoLAhl5IBJ5knBNL3ztB",
  ],
  plink_1T8AZ0LAhl5IBJ5k0juABLKy: [
    "four_shows",
    "price_1T8AKSLAhl5IBJ5kzkEKqoIe",
  ],
  plink_1TJghzLAhl5IBJ5kgZHyciA2: [
    "unlimited",
    "price_1TJg0lLAhl5IBJ5kTGPdLyRc",
  ],
  plink_1T8AW1LAhl5IBJ5kEpmoJxvU: [
    "unlimited",
    "price_1T8AKSLAhl5IBJ5kiZe2K3uQ",
  ],
  plink_1TFHLcLAhl5IBJ5kj7bzFfuh: [
    "multi_club",
    "price_1TFHKALAhl5IBJ5kOj2bDMOO",
  ],
} as const;

export function licensePaymentLink(linkId: string | null) {
  if (!linkId || !Object.hasOwn(paymentLinks, linkId)) return null;
  const [plan, priceId] = paymentLinks[linkId as keyof typeof paymentLinks];
  return { plan, priceId };
}

type CheckoutLineItem = {
  price: { id: string } | null;
  quantity: number | null;
};

export function purchasedLicenseQuantity(
  lineItems: readonly CheckoutLineItem[],
  priceId: string,
): number {
  let quantity = 0;
  for (const item of lineItems) {
    // Optional items like the Secretary License have a different price.
    if (item.price?.id !== priceId) continue;
    if (
      item.quantity === null || !Number.isSafeInteger(item.quantity) ||
      item.quantity < 1
    ) {
      throw new Error("Invalid Stripe license line item quantity");
    }
    quantity += item.quantity;
  }

  if (quantity < 1 || quantity > 999_999) {
    throw new Error("Missing or invalid Stripe license purchase quantity");
  }
  return quantity;
}
