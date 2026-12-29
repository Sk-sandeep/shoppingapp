-- ============================================================================
-- Migrate existing Hollin catalog products & local asset images into MySQL
-- Safe to re-run (idempotent). Preserves all existing dresses & watches too.
-- ============================================================================

USE `ecommerce_db`;

-- Ensure all existing app categories are present alongside Dresses & Watches.
INSERT INTO `categories` (`slug`, `name`, `description`, `image_url`, `card_color`, `is_dark_card`, `sort_order`, `is_active`)
VALUES
  ('dresses',   'Dresses',   'Minimalist day-to-evening dresses in linen, silk, and structured cotton.', 'assets/images/dresses_cover.jpg', '#F7CFD6', FALSE, 1, TRUE),
  ('watches',   'Watches',   'Brushed steel field, dress, and minimalist analog timepieces.',            'assets/images/field_watch.jpg',   '#ECEDEF', FALSE, 2, TRUE),
  ('footwear',  'Footwear',  'Lightweight trail and everyday sneakers.',                                'assets/images/trail_runner.jpg',  '#CFD8C0', FALSE, 3, TRUE),
  ('bags',      'Bags',      'Waxed canvas packs and daily carry essentials.',                          'assets/images/rolltop_pack.jpg',  '#F7CFD6', FALSE, 4, TRUE),
  ('outerwear', 'Outerwear', 'Insulated studio jackets and seasonal layers.',                           'assets/images/puffer_jacket.jpg', '#F2380F', TRUE,  5, TRUE),
  ('knitwear',  'Knitwear',  'Chunky merino cable-knits and soft studio layers.',                       'assets/images/knit_sweater.jpg',  '#2B62D9', TRUE,  6, TRUE),
  ('eyewear',   'Eyewear',   'Bio-acetate frames with polarized UV400 lenses.',                         'assets/images/eyewear.jpg',       '#FBE97A', FALSE, 7, TRUE),
  ('lighting',  'Lighting',  'Sculptural lamps and warm ambient objects.',                              'assets/images/mushroom_lamp.jpg', '#0B4B57', TRUE,  8, TRUE),
  ('ceramics',  'Ceramics',  'Wheel-thrown matte stoneware pieces.',                                    'assets/images/ceramic_vase.jpg',  '#F4CEBE', FALSE, 9, TRUE)
ON DUPLICATE KEY UPDATE
  `name` = VALUES(`name`),
  `image_url` = VALUES(`image_url`),
  `card_color` = VALUES(`card_color`),
  `is_dark_card` = VALUES(`is_dark_card`),
  `sort_order` = VALUES(`sort_order`);

-- Preserve all remaining existing studio products from CatalogData.
INSERT INTO `products` (
  `category_id`, `slug`, `name`, `description`, `material`,
  `base_price`, `card_color`, `is_dark_card`, `in_new_in`, `in_best_sellers`, `is_featured`
)
VALUES
  (
    (SELECT `id` FROM `categories` WHERE `slug` = 'footwear'),
    'trail-runner', 'Trail runner',
    'Lightweight trail silhouette pairing breathable mesh with forest suede overlays and a high-grip gum outsole.',
    'Recycled mesh · Suede · Gum rubber',
    128.00, '#CFD8C0', FALSE, TRUE, TRUE, FALSE
  ),
  (
    (SELECT `id` FROM `categories` WHERE `slug` = 'bags'),
    'roll-top-pack', 'Roll-top pack',
    'Weather-resistant waxed canvas backpack with vegetable-tanned leather straps, solid brass hardware, and a padded 16" sleeve.',
    'Waxed cotton · Full-grain leather',
    165.00, '#F7CFD6', FALSE, TRUE, TRUE, FALSE
  ),
  (
    (SELECT `id` FROM `categories` WHERE `slug` = 'lighting'),
    'mushroom-lamp', 'Mushroom lamp',
    'Sculptural glossy tangerine dome lamp casting a warm ambient halo. Touch-dimmable LED core with braided fabric cord.',
    'Gloss acrylic · Brushed alloy',
    140.00, '#0B4B57', TRUE, FALSE, FALSE, TRUE
  ),
  (
    (SELECT `id` FROM `categories` WHERE `slug` = 'outerwear'),
    'puffer-jacket', 'Puffer jacket',
    'High-loft insulated down jacket in crinkled cobalt ripstop with matte storm zip and warm fleece-lined hand pockets.',
    'Ripstop nylon · 700-fill down',
    210.00, '#F2380F', TRUE, FALSE, TRUE, FALSE
  ),
  (
    (SELECT `id` FROM `categories` WHERE `slug` = 'knitwear'),
    'cable-knit', 'Cable-knit sweater',
    'Chunky heritage cable-knit crew woven in warm ochre merino wool. Relaxed boxy shoulder with ribbed cuffs and hem.',
    '100% extra-fine merino wool',
    135.00, '#2B62D9', TRUE, FALSE, TRUE, FALSE
  ),
  (
    (SELECT `id` FROM `categories` WHERE `slug` = 'eyewear'),
    'tortoise-shades', 'Tortoise eyewear',
    'Hand-polished bio-acetate frames with rich amber tortoiseshell patterning and UV400 polarized gradient lenses.',
    'Bio-acetate · UV400 lenses',
    95.00, '#FBE97A', FALSE, TRUE, TRUE, FALSE
  ),
  (
    (SELECT `id` FROM `categories` WHERE `slug` = 'ceramics'),
    'stoneware-vase', 'Stoneware vase',
    'Wheel-thrown matte ivory vessel with sculptural twin handles. Sealed interior ready for fresh stems or dried botanicals.',
    'Glazed matte stoneware',
    68.00, '#F4CEBE', FALSE, TRUE, FALSE, FALSE
  )
ON DUPLICATE KEY UPDATE
  `name` = VALUES(`name`),
  `description` = VALUES(`description`),
  `material` = VALUES(`material`),
  `base_price` = VALUES(`base_price`),
  `card_color` = VALUES(`card_color`),
  `is_dark_card` = VALUES(`is_dark_card`),
  `in_new_in` = VALUES(`in_new_in`),
  `in_best_sellers` = VALUES(`in_best_sellers`);

-- Preserve exact local studio image paths in `product_images` so every existing asset renders cleanly.
INSERT INTO `product_images` (`product_id`, `image_url`, `alt_text`, `is_primary`, `sort_order`)
SELECT `id`, img.image_url, img.alt_text, TRUE, 1
FROM `products` p
JOIN (
  SELECT 'trail-runner'    AS slug, 'assets/images/trail_runner.jpg'  AS image_url, 'Trail runner studio view'  AS alt_text UNION ALL
  SELECT 'roll-top-pack',           'assets/images/rolltop_pack.jpg',               'Roll-top pack studio view' UNION ALL
  SELECT 'mushroom-lamp',           'assets/images/mushroom_lamp.jpg',              'Mushroom lamp studio view' UNION ALL
  SELECT 'field-watch',             'assets/images/field_watch.jpg',                'Field watch studio view'   UNION ALL
  SELECT 'puffer-jacket',           'assets/images/puffer_jacket.jpg',              'Puffer jacket studio view' UNION ALL
  SELECT 'cable-knit',              'assets/images/knit_sweater.jpg',               'Cable-knit sweater view'   UNION ALL
  SELECT 'tortoise-shades',         'assets/images/eyewear.jpg',                    'Tortoise eyewear view'     UNION ALL
  SELECT 'stoneware-vase',          'assets/images/ceramic_vase.jpg',               'Stoneware vase view'
) img ON img.slug = p.`slug`
WHERE NOT EXISTS (
  SELECT 1 FROM `product_images` existing
  WHERE existing.`product_id` = p.`id` AND existing.`image_url` = img.image_url
);

-- Also map existing real local studio photos as primary fallbacks for the new dress/watch seed rows
-- if they still point only to placeholder example.com URLs, keeping dress/watch rows visibly crisp.
UPDATE `product_images` pi
JOIN `products` p ON p.`id` = pi.`product_id`
SET pi.`image_url` = CASE p.`slug`
  WHEN 'linen-midi-dress'      THEN 'assets/images/knit_sweater.jpg'
  WHEN 'satin-slip-dress'      THEN 'assets/images/rolltop_pack.jpg'
  WHEN 'pleated-wrap-dress'    THEN 'assets/images/ceramic_vase.jpg'
  WHEN 'ribbed-knit-dress'     THEN 'assets/images/knit_sweater.jpg'
  WHEN 'heritage-chrono-watch' THEN 'assets/images/field_watch.jpg'
  WHEN 'minimal-dress-watch'   THEN 'assets/images/field_watch.jpg'
  WHEN 'automatic-diver-watch' THEN 'assets/images/field_watch.jpg'
  ELSE pi.`image_url`
END
WHERE pi.`image_url` LIKE 'https://example.com/%' AND pi.`is_primary` = TRUE;

UPDATE `categories`
SET `image_url` = 'assets/images/knit_sweater.jpg'
WHERE `slug` = 'dresses' AND `image_url` = 'assets/images/dresses_cover.jpg';

-- Seed variants (size, colour, SKU, stock) for the migrated studio items.
INSERT INTO `product_variants` (`product_id`, `sku`, `size`, `colour`, `colour_hex`, `price_override`, `stock_qty`)
VALUES
  ((SELECT `id` FROM `products` WHERE `slug` = 'trail-runner'), 'FTW-TRL-40-SAGE', '40', 'Sage', '#CFD8C0', NULL, 10),
  ((SELECT `id` FROM `products` WHERE `slug` = 'trail-runner'), 'FTW-TRL-41-SAGE', '41', 'Sage', '#CFD8C0', NULL, 14),
  ((SELECT `id` FROM `products` WHERE `slug` = 'trail-runner'), 'FTW-TRL-42-SAGE', '42', 'Sage', '#CFD8C0', NULL, 18),
  ((SELECT `id` FROM `products` WHERE `slug` = 'trail-runner'), 'FTW-TRL-43-SAGE', '43', 'Sage', '#CFD8C0', NULL, 9),
  ((SELECT `id` FROM `products` WHERE `slug` = 'trail-runner'), 'FTW-TRL-44-SAGE', '44', 'Sage', '#CFD8C0', NULL, 6),

  ((SELECT `id` FROM `products` WHERE `slug` = 'roll-top-pack'), 'BAG-RTP-22-FRST', '22L', 'Forest Green', '#2E4A36', NULL, 15),
  ((SELECT `id` FROM `products` WHERE `slug` = 'roll-top-pack'), 'BAG-RTP-28-FRST', '28L', 'Forest Green', '#2E4A36', 179.00, 8),

  ((SELECT `id` FROM `products` WHERE `slug` = 'mushroom-lamp'), 'LGT-MSH-OS-ORNG', 'One size', 'Tangerine', '#F25F0F', NULL, 12),

  ((SELECT `id` FROM `products` WHERE `slug` = 'puffer-jacket'), 'OUT-PUF-XS-COBL', 'XS', 'Cobalt', '#1D4ED8', NULL, 5),
  ((SELECT `id` FROM `products` WHERE `slug` = 'puffer-jacket'), 'OUT-PUF-S-COBL',  'S',  'Cobalt', '#1D4ED8', NULL, 11),
  ((SELECT `id` FROM `products` WHERE `slug` = 'puffer-jacket'), 'OUT-PUF-M-COBL',  'M',  'Cobalt', '#1D4ED8', NULL, 16),
  ((SELECT `id` FROM `products` WHERE `slug` = 'puffer-jacket'), 'OUT-PUF-L-COBL',  'L',  'Cobalt', '#1D4ED8', NULL, 10),
  ((SELECT `id` FROM `products` WHERE `slug` = 'puffer-jacket'), 'OUT-PUF-XL-COBL', 'XL', 'Cobalt', '#1D4ED8', NULL, 4),

  ((SELECT `id` FROM `products` WHERE `slug` = 'cable-knit'), 'KNT-CBL-S-OCHR', 'S', 'Ochre', '#D4A017', NULL, 9),
  ((SELECT `id` FROM `products` WHERE `slug` = 'cable-knit'), 'KNT-CBL-M-OCHR', 'M', 'Ochre', '#D4A017', NULL, 14),
  ((SELECT `id` FROM `products` WHERE `slug` = 'cable-knit'), 'KNT-CBL-L-OCHR', 'L', 'Ochre', '#D4A017', NULL, 7),

  ((SELECT `id` FROM `products` WHERE `slug` = 'tortoise-shades'), 'EYE-TRT-STD-AMBR', 'Standard', 'Tortoise', '#8A5A2B', NULL, 22),
  ((SELECT `id` FROM `products` WHERE `slug` = 'tortoise-shades'), 'EYE-TRT-WID-AMBR', 'Wide',     'Tortoise', '#8A5A2B', NULL, 11),

  ((SELECT `id` FROM `products` WHERE `slug` = 'stoneware-vase'), 'CER-VAS-SML-IVRY', 'Small', 'Ivory', '#F5F2EB', NULL, 14),
  ((SELECT `id` FROM `products` WHERE `slug` = 'stoneware-vase'), 'CER-VAS-TLL-IVRY', 'Tall',  'Ivory', '#F5F2EB', 84.00, 9)
ON DUPLICATE KEY UPDATE
  `stock_qty` = VALUES(`stock_qty`),
  `price_override` = VALUES(`price_override`);
