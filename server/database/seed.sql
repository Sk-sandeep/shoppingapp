-- ============================================================================
-- Hollin E-Commerce Seed Data (Dresses & Watches)
-- Import AFTER running schema.sql
-- Safe to re-run (uses INSERT IGNORE / ON DUPLICATE KEY UPDATE).
-- ============================================================================

USE `ecommerce_db`;

-- ----------------------------------------------------------------------------
-- Users (placeholder hashes — replace with real Argon2/bcrypt hashes in auth!)
-- ----------------------------------------------------------------------------
INSERT INTO `users` (`full_name`, `email`, `phone`, `password_hash`, `role`, `member_tier`)
VALUES
  ('Admin User',  'admin@hollin.store', '+91-9000000001', '$2b$10$REPLACE_WITH_REAL_ADMIN_BCRYPT_HASH',    'admin',    'Store Administrator'),
  ('Alex Mercer', 'alex@hollin.store',  '+91-9000000002', '$2b$10$REPLACE_WITH_REAL_CUSTOMER_BCRYPT_HASH', 'customer', 'Hollin Studio Member'),
  ('Maya Nair',   'maya@hollin.store',  '+91-9000000003', '$2b$10$REPLACE_WITH_REAL_CUSTOMER_BCRYPT_HASH', 'customer', 'Hollin Studio Member')
ON DUPLICATE KEY UPDATE
  `full_name` = VALUES(`full_name`),
  `member_tier` = VALUES(`member_tier`);

-- ----------------------------------------------------------------------------
-- Categories (Dresses & Watches)
-- ----------------------------------------------------------------------------
INSERT INTO `categories` (`slug`, `name`, `description`, `image_url`, `card_color`, `is_dark_card`, `sort_order`, `is_active`)
VALUES
  ('dresses', 'Dresses', 'Minimalist day-to-evening dresses in linen, silk, and structured cotton.', 'assets/images/dresses_cover.jpg', '#F7CFD6', FALSE, 1, TRUE),
  ('watches', 'Watches', 'Brushed steel field, dress, and minimalist analog timepieces.',            'assets/images/field_watch.jpg',   '#ECEDEF', FALSE, 2, TRUE)
ON DUPLICATE KEY UPDATE
  `name` = VALUES(`name`),
  `description` = VALUES(`description`),
  `card_color` = VALUES(`card_color`),
  `sort_order` = VALUES(`sort_order`);

-- ----------------------------------------------------------------------------
-- Products (4 Dresses + 4 Watches)
-- ----------------------------------------------------------------------------
INSERT INTO `products` (
  `category_id`, `slug`, `name`, `description`, `material`,
  `base_price`, `card_color`, `is_dark_card`, `in_new_in`, `in_best_sellers`, `is_featured`
)
VALUES
  -- Dresses
  (
    (SELECT `id` FROM `categories` WHERE `slug` = 'dresses'),
    'linen-midi-dress',
    'Linen midi dress',
    'Breathable A-line midi dress featuring a soft square neckline, concealed side zip, and deep side pockets.',
    '100% European flax linen',
    118.00, '#CFD8C0', FALSE, TRUE, TRUE, FALSE
  ),
  (
    (SELECT `id` FROM `categories` WHERE `slug` = 'dresses'),
    'satin-slip-dress',
    'Satin slip dress',
    'Bias-cut ankle slip dress crafted from lustrous mulberry silk-blend satin with adjustable slender straps.',
    'Silk-blend satin',
    148.50, '#F7CFD6', FALSE, TRUE, TRUE, TRUE
  ),
  (
    (SELECT `id` FROM `categories` WHERE `slug` = 'dresses'),
    'pleated-wrap-dress',
    'Pleated wrap dress',
    'Tailored wrap silhouette with micro-pleated skirt movement, crisp cuffs, and self-tie waist belt.',
    'Recycled crepe georgette',
    132.00, '#F4CEBE', FALSE, TRUE, FALSE, FALSE
  ),
  (
    (SELECT `id` FROM `categories` WHERE `slug` = 'dresses'),
    'ribbed-knit-dress',
    'Ribbed knit dress',
    'Structured crew-neck column dress knitted in fine merino wool for effortless cooler-weather layering.',
    'Extra-fine merino wool',
    129.00, '#2B62D9', TRUE, FALSE, TRUE, FALSE
  ),
  -- Watches
  (
    (SELECT `id` FROM `categories` WHERE `slug` = 'watches'),
    'field-watch',
    'Field watch',
    'Minimalist 38mm stainless steel field watch with crisp matte dial, sapphire crystal, and supple leather strap.',
    '316L steel · Sapphire · Leather',
    180.00, '#ECEDEF', FALSE, FALSE, TRUE, FALSE
  ),
  (
    (SELECT `id` FROM `categories` WHERE `slug` = 'watches'),
    'heritage-chrono-watch',
    'Heritage chronograph',
    'Two-register panda dial chronograph with domed mineral crystal, tachymeter inner ring, and quick-release strap.',
    'Brushed steel · Italian leather',
    245.00, '#0B4B57', TRUE, TRUE, TRUE, FALSE
  ),
  (
    (SELECT `id` FROM `categories` WHERE `slug` = 'watches'),
    'minimal-dress-watch',
    'Minimal dress watch',
    'Ultra-slim 7mm dress timepiece with sunburst champagne dial, baton indices, and tapered mesh bracelet.',
    'Polished steel · Sapphire glass',
    199.99, '#FBE97A', FALSE, TRUE, TRUE, FALSE
  ),
  (
    (SELECT `id` FROM `categories` WHERE `slug` = 'watches'),
    'automatic-diver-watch',
    'Automatic diver watch',
    '200m water-resistant dive watch powered by a 24-jewel automatic movement with luminous indices and ceramic bezel.',
    '316L steel · Ceramic bezel',
    320.00, '#F2380F', TRUE, FALSE, TRUE, FALSE
  )
ON DUPLICATE KEY UPDATE
  `name` = VALUES(`name`),
  `base_price` = VALUES(`base_price`),
  `description` = VALUES(`description`),
  `in_new_in` = VALUES(`in_new_in`),
  `in_best_sellers` = VALUES(`in_best_sellers`),
  `is_featured` = VALUES(`is_featured`);

-- ----------------------------------------------------------------------------
-- Product Images
-- Replace placeholder paths with your real uploaded/hosted URLs as needed.
-- Existing local `assets/images/field_watch.jpg` is reused for Field watch.
-- ----------------------------------------------------------------------------
INSERT IGNORE INTO `product_images` (`product_id`, `image_url`, `alt_text`, `is_primary`, `sort_order`)
SELECT `id`, 'assets/images/field_watch.jpg', 'Field watch front view', TRUE, 1
FROM `products` WHERE `slug` = 'field-watch';

INSERT IGNORE INTO `product_images` (`product_id`, `image_url`, `alt_text`, `is_primary`, `sort_order`)
VALUES
  ((SELECT `id` FROM `products` WHERE `slug` = 'linen-midi-dress'),      'https://example.com/images/linen-midi-front.jpg',   'Linen midi dress front view', TRUE,  1),
  ((SELECT `id` FROM `products` WHERE `slug` = 'linen-midi-dress'),      'https://example.com/images/linen-midi-detail.jpg',  'Linen midi dress fabric detail', FALSE, 2),
  ((SELECT `id` FROM `products` WHERE `slug` = 'satin-slip-dress'),      'https://example.com/images/satin-slip-front.jpg',   'Satin slip dress front view', TRUE,  1),
  ((SELECT `id` FROM `products` WHERE `slug` = 'pleated-wrap-dress'),    'https://example.com/images/pleated-wrap-front.jpg', 'Pleated wrap dress front view', TRUE, 1),
  ((SELECT `id` FROM `products` WHERE `slug` = 'ribbed-knit-dress'),     'https://example.com/images/ribbed-knit-front.jpg',  'Ribbed knit dress front view', TRUE,  1),
  ((SELECT `id` FROM `products` WHERE `slug` = 'heritage-chrono-watch'), 'https://example.com/images/chrono-front.jpg',       'Heritage chronograph front view', TRUE, 1),
  ((SELECT `id` FROM `products` WHERE `slug` = 'minimal-dress-watch'),   'https://example.com/images/minimal-dress-watch.jpg','Minimal dress watch front view', TRUE, 1),
  ((SELECT `id` FROM `products` WHERE `slug` = 'automatic-diver-watch'), 'https://example.com/images/diver-watch-front.jpg',  'Automatic diver watch front view', TRUE, 1);

-- ----------------------------------------------------------------------------
-- Product Variants (size, colour, SKU, stock)
-- ----------------------------------------------------------------------------
INSERT INTO `product_variants` (`product_id`, `sku`, `size`, `colour`, `colour_hex`, `price_override`, `stock_qty`)
VALUES
  -- Linen midi dress
  ((SELECT `id` FROM `products` WHERE `slug` = 'linen-midi-dress'), 'DRS-LIN-S-SAGE',  'S', 'Sage',     '#9CAF88', NULL, 18),
  ((SELECT `id` FROM `products` WHERE `slug` = 'linen-midi-dress'), 'DRS-LIN-M-SAGE',  'M', 'Sage',     '#9CAF88', NULL, 24),
  ((SELECT `id` FROM `products` WHERE `slug` = 'linen-midi-dress'), 'DRS-LIN-L-SAGE',  'L', 'Sage',     '#9CAF88', NULL, 12),
  ((SELECT `id` FROM `products` WHERE `slug` = 'linen-midi-dress'), 'DRS-LIN-M-IVRY',  'M', 'Ivory',    '#F5F2EB', NULL, 15),

  -- Satin slip dress
  ((SELECT `id` FROM `products` WHERE `slug` = 'satin-slip-dress'), 'DRS-SAT-XS-ROSE', 'XS', 'Blush',    '#E8B4BC', NULL, 8),
  ((SELECT `id` FROM `products` WHERE `slug` = 'satin-slip-dress'), 'DRS-SAT-S-ROSE',  'S',  'Blush',    '#E8B4BC', NULL, 16),
  ((SELECT `id` FROM `products` WHERE `slug` = 'satin-slip-dress'), 'DRS-SAT-M-ROSE',  'M',  'Blush',    '#E8B4BC', NULL, 14),
  ((SELECT `id` FROM `products` WHERE `slug` = 'satin-slip-dress'), 'DRS-SAT-M-NOIR',  'M',  'Obsidian', '#161616', 155.00, 10),

  -- Pleated wrap dress
  ((SELECT `id` FROM `products` WHERE `slug` = 'pleated-wrap-dress'), 'DRS-WRP-S-TERA', 'S', 'Terracotta', '#C96F53', NULL, 11),
  ((SELECT `id` FROM `products` WHERE `slug` = 'pleated-wrap-dress'), 'DRS-WRP-M-TERA', 'M', 'Terracotta', '#C96F53', NULL, 19),
  ((SELECT `id` FROM `products` WHERE `slug` = 'pleated-wrap-dress'), 'DRS-WRP-L-TERA', 'L', 'Terracotta', '#C96F53', NULL, 7),

  -- Ribbed knit dress
  ((SELECT `id` FROM `products` WHERE `slug` = 'ribbed-knit-dress'), 'DRS-KNT-S-COBL', 'S', 'Cobalt',   '#2B62D9', NULL, 13),
  ((SELECT `id` FROM `products` WHERE `slug` = 'ribbed-knit-dress'), 'DRS-KNT-M-COBL', 'M', 'Cobalt',   '#2B62D9', NULL, 17),
  ((SELECT `id` FROM `products` WHERE `slug` = 'ribbed-knit-dress'), 'DRS-KNT-L-CHAR', 'L', 'Charcoal', '#3A3D40', NULL, 9),

  -- Field watch
  ((SELECT `id` FROM `products` WHERE `slug` = 'field-watch'), 'WTC-FLD-38-VERM', '38mm', 'Vermilion', '#F2380F', NULL, 20),
  ((SELECT `id` FROM `products` WHERE `slug` = 'field-watch'), 'WTC-FLD-40-VERM', '40mm', 'Vermilion', '#F2380F', 190.00, 14),
  ((SELECT `id` FROM `products` WHERE `slug` = 'field-watch'), 'WTC-FLD-38-OLIV', '38mm', 'Olive',     '#556B2F', NULL, 11),

  -- Heritage chronograph
  ((SELECT `id` FROM `products` WHERE `slug` = 'heritage-chrono-watch'), 'WTC-CHR-40-PAND', '40mm', 'Panda / Tan', '#C68B59', NULL, 9),
  ((SELECT `id` FROM `products` WHERE `slug` = 'heritage-chrono-watch'), 'WTC-CHR-42-NAVY', '42mm', 'Deep Navy',   '#1B3A4B', 260.00, 6),

  -- Minimal dress watch
  ((SELECT `id` FROM `products` WHERE `slug` = 'minimal-dress-watch'), 'WTC-MIN-36-CHMP', '36mm', 'Champagne / Steel', '#D8C79E', NULL, 18),
  ((SELECT `id` FROM `products` WHERE `slug` = 'minimal-dress-watch'), 'WTC-MIN-38-GOLD', '38mm', 'Champagne / Gold',  '#C9A227', 219.99, 10),

  -- Automatic diver watch
  ((SELECT `id` FROM `products` WHERE `slug` = 'automatic-diver-watch'), 'WTC-DIV-41-BLCK', '41mm', 'Black Steel', '#141414', NULL, 12),
  ((SELECT `id` FROM `products` WHERE `slug` = 'automatic-diver-watch'), 'WTC-DIV-41-TEAL', '41mm', 'Petrol Teal', '#0B4B57', 335.00, 5)
ON DUPLICATE KEY UPDATE
  `stock_qty` = VALUES(`stock_qty`),
  `price_override` = VALUES(`price_override`);

-- ----------------------------------------------------------------------------
-- Sample Address (Alex Mercer)
-- ----------------------------------------------------------------------------
INSERT INTO `addresses` (
  `user_id`, `label`, `recipient_name`, `phone`, `line1`, `line2`, `city`, `state`, `postal_code`, `country`, `is_default`
)
SELECT
  u.`id`, 'Home', 'Alex Mercer', '+91-9000000002', '100 Feet Road, Indiranagar', 'Apt 4B',
  'Bengaluru', 'Karnataka', '560038', 'India', TRUE
FROM `users` u
WHERE u.`email` = 'alex@hollin.store'
  AND NOT EXISTS (
    SELECT 1 FROM `addresses` a WHERE a.`user_id` = u.`id` AND a.`label` = 'Home'
  );

-- ----------------------------------------------------------------------------
-- Sample Active Cart & Cart Item (Alex Mercer)
-- ----------------------------------------------------------------------------
INSERT IGNORE INTO `carts` (`user_id`, `session_token`, `status`)
SELECT `id`, 'sess_demo_alex_001', 'active'
FROM `users` WHERE `email` = 'alex@hollin.store';

INSERT INTO `cart_items` (`cart_id`, `variant_id`, `quantity`)
SELECT c.`id`, v.`id`, 1
FROM `carts` c
JOIN `product_variants` v ON v.`sku` = 'DRS-LIN-M-SAGE'
WHERE c.`session_token` = 'sess_demo_alex_001'
ON DUPLICATE KEY UPDATE `quantity` = VALUES(`quantity`);

-- ----------------------------------------------------------------------------
-- Sample Wishlist (Alex Mercer)
-- ----------------------------------------------------------------------------
INSERT IGNORE INTO `wishlist` (`user_id`, `product_id`)
SELECT u.`id`, p.`id`
FROM `users` u
JOIN `products` p ON p.`slug` IN ('satin-slip-dress', 'field-watch')
WHERE u.`email` = 'alex@hollin.store';

-- ----------------------------------------------------------------------------
-- Sample Order, Order Items & Payment (Maya Nair)
-- ----------------------------------------------------------------------------
INSERT IGNORE INTO `orders` (
  `order_number`, `user_id`, `currency_code`,
  `subtotal`, `shipping_fee`, `discount_amount`, `total_amount`, `status`,
  `shipping_name`, `shipping_phone`, `shipping_line1`, `shipping_city`,
  `shipping_state`, `shipping_postal`, `shipping_country`
)
SELECT
  'ORD-1001', u.`id`, 'USD',
  328.50, 0.00, 0.00, 328.50, 'delivered',
  'Maya Nair', '+91-9000000003', '14 MG Road', 'Kochi',
  'Kerala', '682016', 'India'
FROM `users` u WHERE u.`email` = 'maya@hollin.store';

INSERT INTO `order_items` (
  `order_id`, `product_id`, `variant_id`, `sku_snapshot`,
  `product_name`, `size`, `colour`, `unit_price`, `quantity`, `line_total`
)
SELECT o.`id`, p.`id`, v.`id`, v.`sku`, p.`name`, v.`size`, v.`colour`, 148.50, 1, 148.50
FROM `orders` o
JOIN `products` p ON p.`slug` = 'satin-slip-dress'
JOIN `product_variants` v ON v.`sku` = 'DRS-SAT-S-ROSE'
WHERE o.`order_number` = 'ORD-1001'
  AND NOT EXISTS (
    SELECT 1 FROM `order_items` oi WHERE oi.`order_id` = o.`id` AND oi.`sku_snapshot` = 'DRS-SAT-S-ROSE'
  );

INSERT INTO `order_items` (
  `order_id`, `product_id`, `variant_id`, `sku_snapshot`,
  `product_name`, `size`, `colour`, `unit_price`, `quantity`, `line_total`
)
SELECT o.`id`, p.`id`, v.`id`, v.`sku`, p.`name`, v.`size`, v.`colour`, 180.00, 1, 180.00
FROM `orders` o
JOIN `products` p ON p.`slug` = 'field-watch'
JOIN `product_variants` v ON v.`sku` = 'WTC-FLD-38-VERM'
WHERE o.`order_number` = 'ORD-1001'
  AND NOT EXISTS (
    SELECT 1 FROM `order_items` oi WHERE oi.`order_id` = o.`id` AND oi.`sku_snapshot` = 'WTC-FLD-38-VERM'
  );

INSERT IGNORE INTO `payments` (
  `order_id`, `provider`, `method`, `transaction_ref`, `amount`, `currency_code`,
  `status`, `card_last4`, `card_brand`, `paid_at`
)
SELECT `id`, 'razorpay', 'card', 'pay_demo_1001', 328.50, 'USD', 'paid', '4821', 'Visa', CURRENT_TIMESTAMP
FROM `orders` WHERE `order_number` = 'ORD-1001';

-- ----------------------------------------------------------------------------
-- Sample Reviews (Verified purchases by Maya Nair)
-- ----------------------------------------------------------------------------
INSERT IGNORE INTO `reviews` (
  `product_id`, `user_id`, `order_item_id`, `rating`, `title`, `comment`, `is_verified_purchase`
)
SELECT
  p.`id`, u.`id`, oi.`id`, 5,
  'Drape and finish feel effortless',
  'The bias cut sits cleanly and the blush tone matches the studio photos.',
  TRUE
FROM `products` p
JOIN `users` u ON u.`email` = 'maya@hollin.store'
LEFT JOIN `order_items` oi ON oi.`sku_snapshot` = 'DRS-SAT-S-ROSE'
WHERE p.`slug` = 'satin-slip-dress';

INSERT IGNORE INTO `reviews` (
  `product_id`, `user_id`, `order_item_id`, `rating`, `title`, `comment`, `is_verified_purchase`
)
SELECT
  p.`id`, u.`id`, oi.`id`, 5,
  'Clean everyday timepiece',
  'Crisp legible dial and the 38mm case fits comfortably all day.',
  TRUE
FROM `products` p
JOIN `users` u ON u.`email` = 'maya@hollin.store'
LEFT JOIN `order_items` oi ON oi.`sku_snapshot` = 'WTC-FLD-38-VERM'
WHERE p.`slug` = 'field-watch';
