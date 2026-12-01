import { assertEquals, assertThrows } from "jsr:@std/assert@1";
import {
  licensePaymentLink,
  purchasedLicenseQuantity,
} from "./payment_links.ts";

Deno.test("counts all purchased token units even with a discount and an unrelated add-on", () => {
  const license = licensePaymentLink("plink_1T8AUlLAhl5IBJ5keevfZsgC")!;
  assertEquals(license.plan, "single_show");
  const discounted = {
    price: { id: license.priceId },
    quantity: 2,
    amount_total: 0,
  };
  assertEquals(
    purchasedLicenseQuantity([
      { price: { id: license.priceId }, quantity: 1 },
      discounted,
      { price: { id: "price_1TFHKALAhl5IBJ5kOj2bDMOO" }, quantity: 1 },
    ], license.priceId),
    3,
  );
});

Deno.test("uses the finalized quantity for prepaid annual access", () => {
  const license = licensePaymentLink("plink_1TJghzLAhl5IBJ5kgZHyciA2")!;
  assertEquals(license.plan, "unlimited");
  assertEquals(
    purchasedLicenseQuantity(
      [{ price: { id: license.priceId }, quantity: 2 }],
      license.priceId,
    ),
    2,
  );
});

Deno.test("rejects missing or malformed quantities without defaulting to one", () => {
  assertEquals(licensePaymentLink("unknown_link"), null);
  assertThrows(() =>
    purchasedLicenseQuantity(
      [{ price: { id: "other_price" }, quantity: 3 }],
      "license_price",
    )
  );
  for (const quantity of [null, 0, -1, 1.5]) {
    assertThrows(() =>
      purchasedLicenseQuantity(
        [{ price: { id: "license_price" }, quantity }],
        "license_price",
      )
    );
  }
});
