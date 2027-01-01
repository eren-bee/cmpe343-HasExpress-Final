-- HasExpress (CMPE 343 Final Project) reproducible fresh database schema.
-- Target an already-created empty isolated MySQL 8+ schema before running this script.
-- This file intentionally omits CREATE DATABASE, USE, DROP DATABASE, and GRANT statements
-- so it can never accidentally select or modify cmpe343 or another existing database.

SET NAMES utf8mb4;
SET time_zone = '+03:00';

-- 1. Registered users (Customer, Seller, Admin, Carrier).
-- Every registered user carries a wallet_balance; Carrier wallet access is read-only in settings
-- unless the instructor grants broader rights.
CREATE TABLE IF NOT EXISTS users (
    id                  INT            NOT NULL AUTO_INCREMENT,
    username            VARCHAR(30)    NOT NULL,
    password_hash       VARCHAR(255)   NOT NULL,
    name                VARCHAR(50)    NOT NULL,
    surname             VARCHAR(50)    NOT NULL,
    full_name           VARCHAR(101)   NOT NULL,
    email               VARCHAR(100)   NULL,
    role                ENUM('CUSTOMER', 'SELLER', 'ADMIN', 'CARRIER') NOT NULL DEFAULT 'CUSTOMER',
    seller_status       ENUM('NONE', 'PENDING', 'APPROVED', 'REJECTED') NOT NULL DEFAULT 'NONE',
    store_name          VARCHAR(100)   NULL,
    is_banned           BOOLEAN        NOT NULL DEFAULT FALSE,
    banned_at           TIMESTAMP      NULL DEFAULT NULL,
    ban_reason          VARCHAR(255)   NULL DEFAULT NULL,
    wallet_balance      DECIMAL(14, 2) NOT NULL DEFAULT 0.00,
    loyalty_spend_total DECIMAL(14, 2) NOT NULL DEFAULT 0.00,
    lifetime_points     INT            NOT NULL DEFAULT 0,
    spendable_points    INT            NOT NULL DEFAULT 0,
    version             INT            NOT NULL DEFAULT 0,
    created_at          TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at          TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    CONSTRAINT pk_users PRIMARY KEY (id),
    CONSTRAINT uq_users_username UNIQUE (username),
    CONSTRAINT uq_users_email UNIQUE (email),
    CONSTRAINT chk_users_balances CHECK (
        wallet_balance >= 0.00
        AND loyalty_spend_total >= 0.00
        AND lifetime_points >= 0
        AND spendable_points >= 0
        AND spendable_points <= lifetime_points
    ),
    CONSTRAINT chk_users_role_seller_guard CHECK (
        NOT (role IN ('ADMIN', 'CARRIER') AND seller_status = 'PENDING')
    ),
    INDEX idx_users_role_banned (role, is_banned),
    INDEX idx_users_seller_status (seller_status),
    INDEX idx_users_leaderboard (lifetime_points DESC, id ASC)
) ENGINE = InnoDB
  DEFAULT CHARSET = utf8mb4
  COLLATE = utf8mb4_unicode_ci;

-- 2. Catalog products with LONGBLOB image storage and stock threshold for 2x pricing.
CREATE TABLE IF NOT EXISTS products (
    id                INT            NOT NULL AUTO_INCREMENT,
    seller_id         INT            NOT NULL,
    name              VARCHAR(150)   NOT NULL,
    description       VARCHAR(1000)  NULL,
    category          ENUM('HOME_AND_FURNITURE', 'STATIONERY_AND_OFFICE', 'ELECTRONICS') NOT NULL,
    base_price        DECIMAL(12, 2) NOT NULL,
    vat_percent       DECIMAL(5, 2)  NOT NULL DEFAULT 20.00,
    stock_quantity    INT            NOT NULL DEFAULT 0,
    stock_threshold   INT            NOT NULL DEFAULT 5,
    product_condition ENUM('NEW', 'SECOND_HAND') NOT NULL DEFAULT 'NEW',
    image_data        LONGBLOB       NOT NULL,
    image_mime_type   VARCHAR(50)    NOT NULL DEFAULT 'image/png',
    is_active         BOOLEAN        NOT NULL DEFAULT TRUE,
    version           INT            NOT NULL DEFAULT 0,
    created_at        TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at        TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    CONSTRAINT pk_products PRIMARY KEY (id),
    CONSTRAINT fk_products_seller FOREIGN KEY (seller_id) REFERENCES users (id),
    CONSTRAINT uq_products_id_seller UNIQUE (id, seller_id),
    CONSTRAINT chk_products_values CHECK (
        base_price > 0.00
        AND vat_percent >= 0.00 AND vat_percent <= 100.00
        AND stock_quantity >= 0
        AND stock_threshold >= 0
    ),
    INDEX idx_products_seller_active (seller_id, is_active),
    INDEX idx_products_category_active (category, is_active),
    INDEX idx_products_name (name)
) ENGINE = InnoDB
  DEFAULT CHARSET = utf8mb4
  COLLATE = utf8mb4_unicode_ci;

-- 3. Persistent shopping cart lines.
CREATE TABLE IF NOT EXISTS cart_items (
    user_id    INT       NOT NULL,
    product_id INT       NOT NULL,
    quantity   INT       NOT NULL,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    CONSTRAINT pk_cart_items PRIMARY KEY (user_id, product_id),
    CONSTRAINT fk_cart_items_user FOREIGN KEY (user_id) REFERENCES users (id),
    CONSTRAINT fk_cart_items_product FOREIGN KEY (product_id) REFERENCES products (id),
    CONSTRAINT chk_cart_items_quantity CHECK (quantity > 0)
) ENGINE = InnoDB
  DEFAULT CHARSET = utf8mb4
  COLLATE = utf8mb4_unicode_ci;

-- 4. Synthetic saved credit cards (salted one-way hash verifier only; full PAN and CVV are NEVER stored).
CREATE TABLE IF NOT EXISTS saved_cards (
    id               INT            NOT NULL AUTO_INCREMENT,
    user_id          INT            NOT NULL,
    cardholder_name  VARCHAR(100)   NOT NULL,
    card_brand       ENUM('VISA', 'MASTERCARD', 'TROY') NOT NULL,
    card_number_hash VARCHAR(255)   NOT NULL,
    last_four        CHAR(4)        NOT NULL,
    expiry_month     TINYINT        NOT NULL,
    expiry_year      SMALLINT       NOT NULL,
    credit_limit     DECIMAL(14, 2) NOT NULL,
    used_amount      DECIMAL(14, 2) NOT NULL DEFAULT 0.00,
    is_active        BOOLEAN        NOT NULL DEFAULT TRUE,
    version          INT            NOT NULL DEFAULT 0,
    created_at       TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at       TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    CONSTRAINT pk_saved_cards PRIMARY KEY (id),
    CONSTRAINT fk_saved_cards_user FOREIGN KEY (user_id) REFERENCES users (id),
    CONSTRAINT chk_saved_cards_values CHECK (
        expiry_month BETWEEN 1 AND 12
        AND expiry_year BETWEEN 2024 AND 2100
        AND credit_limit > 0.00
        AND used_amount >= 0.00
        AND used_amount <= credit_limit
    ),
    INDEX idx_saved_cards_user_active (user_id, is_active)
) ENGINE = InnoDB
  DEFAULT CHARSET = utf8mb4
  COLLATE = utf8mb4_unicode_ci;

-- 5. Scheduled promotional campaigns (start-inclusive, end-exclusive in Europe/Istanbul).
CREATE TABLE IF NOT EXISTS campaigns (
    id                  INT            NOT NULL AUTO_INCREMENT,
    created_by_admin_id INT            NOT NULL,
    name                VARCHAR(120)   NOT NULL,
    target_type         ENUM('ALL', 'CATEGORY', 'PRODUCT') NOT NULL,
    target_category     ENUM('HOME_AND_FURNITURE', 'STATIONERY_AND_OFFICE', 'ELECTRONICS') NULL,
    target_product_id   INT            NULL,
    discount_type       ENUM('PERCENTAGE', 'FIXED') NOT NULL,
    discount_value      DECIMAL(12, 2) NOT NULL,
    starts_at           DATETIME       NOT NULL,
    ends_at             DATETIME       NOT NULL,
    is_active           BOOLEAN        NOT NULL DEFAULT TRUE,
    version             INT            NOT NULL DEFAULT 0,
    created_at          TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at          TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    CONSTRAINT pk_campaigns PRIMARY KEY (id),
    CONSTRAINT fk_campaigns_admin FOREIGN KEY (created_by_admin_id) REFERENCES users (id),
    CONSTRAINT fk_campaigns_product FOREIGN KEY (target_product_id) REFERENCES products (id),
    CONSTRAINT chk_campaigns_values CHECK (
        ends_at > starts_at
        AND discount_value > 0.00
        AND (discount_type = 'FIXED' OR discount_value <= 100.00)
        AND (
            (target_type = 'ALL' AND target_category IS NULL AND target_product_id IS NULL)
            OR (target_type = 'CATEGORY' AND target_category IS NOT NULL AND target_product_id IS NULL)
            OR (target_type = 'PRODUCT' AND target_category IS NULL AND target_product_id IS NOT NULL)
        )
    ),
    INDEX idx_campaigns_schedule (is_active, starts_at, ends_at)
) ENGINE = InnoDB
  DEFAULT CHARSET = utf8mb4
  COLLATE = utf8mb4_unicode_ci;

-- 6. Customer orders (COD retired; supports CREDIT_CARD or WALLET and 4-step fulfillment).
CREATE TABLE IF NOT EXISTS orders (
    id                 INT            NOT NULL AUTO_INCREMENT,
    customer_id        INT            NOT NULL,
    carrier_id         INT            NULL,
    payment_method     ENUM('CREDIT_CARD', 'WALLET') NOT NULL,
    saved_card_id      INT            NULL,
    masked_payment_ref VARCHAR(64)    NOT NULL,
    status             ENUM('PENDING', 'PREPARING', 'ON_THE_WAY', 'DELIVERED', 'CANCELLED_UNDONE') NOT NULL DEFAULT 'PENDING',
    items_total        DECIMAL(14, 2) NOT NULL,
    campaign_discount  DECIMAL(14, 2) NOT NULL DEFAULT 0.00,
    loyalty_tier       ENUM('NONE', 'BRONZE', 'SILVER', 'GOLD') NOT NULL DEFAULT 'NONE',
    loyalty_discount   DECIMAL(14, 2) NOT NULL DEFAULT 0.00,
    coupon_discount    DECIMAL(14, 2) NOT NULL DEFAULT 0.00,
    shipping_fee       DECIMAL(14, 2) NOT NULL DEFAULT 0.00,
    total              DECIMAL(14, 2) NOT NULL,
    idempotency_key    VARCHAR(64)    NOT NULL,
    version            INT            NOT NULL DEFAULT 0,
    created_at         TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at         TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    delivered_at       TIMESTAMP      NULL DEFAULT NULL,
    CONSTRAINT pk_orders PRIMARY KEY (id),
    CONSTRAINT uq_orders_idempotency UNIQUE (idempotency_key),
    CONSTRAINT fk_orders_customer FOREIGN KEY (customer_id) REFERENCES users (id),
    CONSTRAINT fk_orders_carrier FOREIGN KEY (carrier_id) REFERENCES users (id),
    CONSTRAINT fk_orders_saved_card FOREIGN KEY (saved_card_id) REFERENCES saved_cards (id),
    CONSTRAINT chk_orders_amounts CHECK (
        items_total >= 0.00
        AND campaign_discount >= 0.00
        AND loyalty_discount >= 0.00
        AND coupon_discount >= 0.00
        AND shipping_fee >= 0.00
        AND loyalty_discount + coupon_discount <= items_total
        AND total = items_total - loyalty_discount - coupon_discount + shipping_fee
        AND total >= 0.00
    ),
    INDEX idx_orders_customer_created (customer_id, created_at),
    INDEX idx_orders_carrier_status (carrier_id, status),
    INDEX idx_orders_pool (status, carrier_id, created_at)
) ENGINE = InnoDB
  DEFAULT CHARSET = utf8mb4
  COLLATE = utf8mb4_unicode_ci;

-- 7. Frozen order line snapshots (multi-seller orders supported).
CREATE TABLE IF NOT EXISTS order_items (
    id                   INT            NOT NULL AUTO_INCREMENT,
    order_id             INT            NOT NULL,
    product_id           INT            NOT NULL,
    seller_id            INT            NOT NULL,
    product_name         VARCHAR(150)   NOT NULL,
    quantity             INT            NOT NULL,
    base_unit_price      DECIMAL(12, 2) NOT NULL,
    effective_unit_price DECIMAL(12, 2) NOT NULL,
    low_stock_doubled    BOOLEAN        NOT NULL DEFAULT FALSE,
    campaign_id          INT            NULL,
    campaign_discount    DECIMAL(14, 2) NOT NULL DEFAULT 0.00,
    vat_percent          DECIMAL(5, 2)  NOT NULL,
    vat_amount           DECIMAL(14, 2) NOT NULL,
    line_total           DECIMAL(14, 2) NOT NULL,
    CONSTRAINT pk_order_items PRIMARY KEY (id),
    CONSTRAINT fk_order_items_order FOREIGN KEY (order_id) REFERENCES orders (id),
    CONSTRAINT fk_order_items_product_seller FOREIGN KEY (product_id, seller_id) REFERENCES products (id, seller_id),
    CONSTRAINT fk_order_items_campaign FOREIGN KEY (campaign_id) REFERENCES campaigns (id),
    CONSTRAINT chk_order_items_amounts CHECK (
        quantity > 0
        AND base_unit_price > 0.00
        AND effective_unit_price >= base_unit_price
        AND campaign_discount >= 0.00
        AND vat_percent BETWEEN 0.00 AND 100.00
        AND vat_amount >= 0.00
        AND line_total >= 0.00
    ),
    INDEX idx_order_items_order (order_id),
    INDEX idx_order_items_seller_order (seller_id, order_id),
    INDEX idx_order_items_product (product_id)
) ENGINE = InnoDB
  DEFAULT CHARSET = utf8mb4
  COLLATE = utf8mb4_unicode_ci;

-- 8. Wallet ledger entries (top-up, strict-above-threshold bonus, payments, and compensating reversals).
CREATE TABLE IF NOT EXISTS wallet_transactions (
    id               INT            NOT NULL AUTO_INCREMENT,
    user_id          INT            NOT NULL,
    tx_type          ENUM('TOP_UP', 'TOP_UP_BONUS', 'ORDER_PAYMENT', 'ORDER_REFUND', 'TOP_UP_REVERSAL', 'BONUS_REVERSAL') NOT NULL,
    amount           DECIMAL(14, 2) NOT NULL,
    balance_after    DECIMAL(14, 2) NOT NULL,
    related_order_id INT            NULL,
    related_card_id  INT            NULL,
    reversal_of_id   INT            NULL,
    description      VARCHAR(255)   NOT NULL,
    created_at       TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_wallet_transactions PRIMARY KEY (id),
    CONSTRAINT fk_wallet_tx_user FOREIGN KEY (user_id) REFERENCES users (id),
    CONSTRAINT fk_wallet_tx_order FOREIGN KEY (related_order_id) REFERENCES orders (id),
    CONSTRAINT fk_wallet_tx_card FOREIGN KEY (related_card_id) REFERENCES saved_cards (id),
    CONSTRAINT fk_wallet_tx_reversal FOREIGN KEY (reversal_of_id) REFERENCES wallet_transactions (id),
    CONSTRAINT chk_wallet_tx_values CHECK (
        amount <> 0.00
        AND balance_after >= 0.00
    ),
    INDEX idx_wallet_tx_user_created (user_id, created_at DESC)
) ENGINE = InnoDB
  DEFAULT CHARSET = utf8mb4
  COLLATE = utf8mb4_unicode_ci;

-- 9. Immutable invoice snapshots stored as CLOB (LONGTEXT).
CREATE TABLE IF NOT EXISTS invoices (
    id             INT         NOT NULL AUTO_INCREMENT,
    order_id       INT         NOT NULL,
    invoice_number VARCHAR(40) NOT NULL,
    status         ENUM('ISSUED', 'VOIDED_BY_UNDO') NOT NULL DEFAULT 'ISSUED',
    snapshot_clob  LONGTEXT    NOT NULL,
    issued_at      TIMESTAMP   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    voided_at      TIMESTAMP   NULL DEFAULT NULL,
    CONSTRAINT pk_invoices PRIMARY KEY (id),
    CONSTRAINT uq_invoices_order UNIQUE (order_id),
    CONSTRAINT uq_invoices_number UNIQUE (invoice_number),
    CONSTRAINT fk_invoices_order FOREIGN KEY (order_id) REFERENCES orders (id)
) ENGINE = InnoDB
  DEFAULT CHARSET = utf8mb4
  COLLATE = utf8mb4_unicode_ci;

-- 10. Structured business transaction audit logs stored as CLOB (LONGTEXT).
-- Never contains passwords, password hashes, full card numbers, or CVV.
CREATE TABLE IF NOT EXISTS transaction_logs (
    id            INT         NOT NULL AUTO_INCREMENT,
    actor_user_id INT         NOT NULL,
    event_type    VARCHAR(60) NOT NULL,
    entity_type   VARCHAR(40) NOT NULL,
    entity_id     INT         NOT NULL,
    payload_clob  LONGTEXT    NOT NULL,
    created_at    TIMESTAMP   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_transaction_logs PRIMARY KEY (id),
    CONSTRAINT fk_tx_logs_actor FOREIGN KEY (actor_user_id) REFERENCES users (id),
    INDEX idx_tx_logs_entity (entity_type, entity_id),
    INDEX idx_tx_logs_actor_created (actor_user_id, created_at DESC)
) ENGINE = InnoDB
  DEFAULT CHARSET = utf8mb4
  COLLATE = utf8mb4_unicode_ci;

-- 11. Coupons earned via checkout or bought in the Game Center store.
CREATE TABLE IF NOT EXISTS coupons (
    id              INT            NOT NULL AUTO_INCREMENT,
    customer_id     INT            NOT NULL,
    source_type     ENUM('PURCHASE_REWARD', 'GAME_STORE') NOT NULL,
    earned_order_id INT            NULL,
    used_order_id   INT            NULL,
    points_cost     INT            NOT NULL DEFAULT 0,
    discount_type   ENUM('FIXED', 'PERCENTAGE') NOT NULL,
    discount_value  DECIMAL(12, 2) NOT NULL,
    status          ENUM('AVAILABLE', 'REDEEMED', 'REVOKED') NOT NULL DEFAULT 'AVAILABLE',
    version         INT            NOT NULL DEFAULT 0,
    created_at      TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_coupons PRIMARY KEY (id),
    CONSTRAINT uq_coupons_earned_order UNIQUE (earned_order_id),
    CONSTRAINT uq_coupons_used_order UNIQUE (used_order_id),
    CONSTRAINT fk_coupons_customer FOREIGN KEY (customer_id) REFERENCES users (id),
    CONSTRAINT fk_coupons_earned_order FOREIGN KEY (earned_order_id) REFERENCES orders (id),
    CONSTRAINT fk_coupons_used_order FOREIGN KEY (used_order_id) REFERENCES orders (id),
    CONSTRAINT chk_coupons_values CHECK (
        points_cost >= 0
        AND discount_value > 0.00
        AND (discount_type = 'FIXED' OR discount_value <= 100.00)
        AND (
            (source_type = 'PURCHASE_REWARD' AND earned_order_id IS NOT NULL AND points_cost = 0)
            OR (source_type = 'GAME_STORE' AND earned_order_id IS NULL AND points_cost > 0)
        )
    ),
    INDEX idx_coupons_available (customer_id, status, id)
) ENGINE = InnoDB
  DEFAULT CHARSET = utf8mb4
  COLLATE = utf8mb4_unicode_ci;

-- 12. Product ratings and written reviews (one per purchaser per product, editable with history).
CREATE TABLE IF NOT EXISTS ratings (
    id                INT           NOT NULL AUTO_INCREMENT,
    user_id           INT           NOT NULL,
    product_id        INT           NOT NULL,
    score             TINYINT       NOT NULL,
    review_text       VARCHAR(1000) NULL,
    edit_history_clob LONGTEXT      NULL,
    is_deleted        BOOLEAN       NOT NULL DEFAULT FALSE,
    version           INT           NOT NULL DEFAULT 0,
    created_at        TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at        TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    CONSTRAINT pk_ratings PRIMARY KEY (id),
    CONSTRAINT uq_ratings_user_product UNIQUE (user_id, product_id),
    CONSTRAINT fk_ratings_user FOREIGN KEY (user_id) REFERENCES users (id),
    CONSTRAINT fk_ratings_product FOREIGN KEY (product_id) REFERENCES products (id),
    CONSTRAINT chk_ratings_score CHECK (score BETWEEN 1 AND 5),
    INDEX idx_ratings_product_active (product_id, is_deleted, created_at DESC),
    INDEX idx_ratings_product_score (product_id, is_deleted, score DESC)
) ENGINE = InnoDB
  DEFAULT CHARSET = utf8mb4
  COLLATE = utf8mb4_unicode_ci;

-- 13. Direct Customer <-> Seller product/order conversations.
CREATE TABLE IF NOT EXISTS messages (
    id           INT           NOT NULL AUTO_INCREMENT,
    sender_id    INT           NOT NULL,
    recipient_id INT           NOT NULL,
    product_id   INT           NULL,
    order_id     INT           NULL,
    body         VARCHAR(1000) NOT NULL,
    is_deleted   BOOLEAN       NOT NULL DEFAULT FALSE,
    version      INT           NOT NULL DEFAULT 0,
    sent_at      TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_messages PRIMARY KEY (id),
    CONSTRAINT fk_messages_sender FOREIGN KEY (sender_id) REFERENCES users (id),
    CONSTRAINT fk_messages_recipient FOREIGN KEY (recipient_id) REFERENCES users (id),
    CONSTRAINT fk_messages_product FOREIGN KEY (product_id) REFERENCES products (id),
    CONSTRAINT fk_messages_order FOREIGN KEY (order_id) REFERENCES orders (id),
    CONSTRAINT chk_messages_context CHECK (
        sender_id <> recipient_id
        AND (product_id IS NOT NULL OR order_id IS NOT NULL)
    ),
    INDEX idx_messages_participants (sender_id, recipient_id, sent_at),
    INDEX idx_messages_context (product_id, order_id, sent_at)
) ENGINE = InnoDB
  DEFAULT CHARSET = utf8mb4
  COLLATE = utf8mb4_unicode_ci;

-- 14. Customer-submitted user reports for Admin moderation.
CREATE TABLE IF NOT EXISTS user_reports (
    id                   INT          NOT NULL AUTO_INCREMENT,
    reporter_id          INT          NOT NULL,
    reported_user_id     INT          NOT NULL,
    reason               VARCHAR(500) NOT NULL,
    status               ENUM('OPEN', 'DISMISSED', 'ACTION_TAKEN', 'RETRACTED') NOT NULL DEFAULT 'OPEN',
    reviewed_by_admin_id INT          NULL,
    admin_note           VARCHAR(500) NULL,
    version              INT          NOT NULL DEFAULT 0,
    created_at           TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    reviewed_at          TIMESTAMP    NULL DEFAULT NULL,
    CONSTRAINT pk_user_reports PRIMARY KEY (id),
    CONSTRAINT fk_reports_reporter FOREIGN KEY (reporter_id) REFERENCES users (id),
    CONSTRAINT fk_reports_reported FOREIGN KEY (reported_user_id) REFERENCES users (id),
    CONSTRAINT fk_reports_admin FOREIGN KEY (reviewed_by_admin_id) REFERENCES users (id),
    CONSTRAINT chk_reports_not_self CHECK (reporter_id <> reported_user_id),
    INDEX idx_reports_status_created (status, created_at DESC)
) ENGINE = InnoDB
  DEFAULT CHARSET = utf8mb4
  COLLATE = utf8mb4_unicode_ci;

-- 15. Game Center completed rounds (Weighted Territory 4x4 and Sequence Memory).
CREATE TABLE IF NOT EXISTS game_sessions (
    id               INT       NOT NULL AUTO_INCREMENT,
    user_id          INT       NOT NULL,
    game_type        ENUM('WEIGHTED_TERRITORY', 'SEQUENCE_MEMORY') NOT NULL,
    difficulty       ENUM('EASY', 'NORMAL', 'HARD') NOT NULL DEFAULT 'NORMAL',
    outcome          ENUM('WIN', 'LOSS', 'DRAW') NOT NULL,
    score            INT       NOT NULL,
    points_awarded   INT       NOT NULL DEFAULT 0,
    is_voided_undo   BOOLEAN   NOT NULL DEFAULT FALSE,
    played_at        TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_game_sessions PRIMARY KEY (id),
    CONSTRAINT fk_game_sessions_user FOREIGN KEY (user_id) REFERENCES users (id),
    CONSTRAINT chk_game_sessions_values CHECK (
        score >= 0
        AND points_awarded >= 0
        AND (outcome = 'WIN' OR points_awarded = 0)
    ),
    INDEX idx_game_sessions_user_played (user_id, played_at DESC)
) ENGINE = InnoDB
  DEFAULT CHARSET = utf8mb4
  COLLATE = utf8mb4_unicode_ci;

-- 16. Account profile change history supporting confirmation-gated undo.
-- Passwords and password hashes are intentionally excluded from this audit table.
CREATE TABLE IF NOT EXISTS profile_changes (
    id         INT          NOT NULL AUTO_INCREMENT,
    user_id    INT          NOT NULL,
    field_name ENUM('USERNAME', 'NAME', 'SURNAME', 'EMAIL', 'STORE_NAME') NOT NULL,
    old_value  VARCHAR(255) NULL,
    new_value  VARCHAR(255) NOT NULL,
    changed_at TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    undone_at  TIMESTAMP    NULL DEFAULT NULL,
    CONSTRAINT pk_profile_changes PRIMARY KEY (id),
    CONSTRAINT fk_profile_changes_user FOREIGN KEY (user_id) REFERENCES users (id),
    INDEX idx_profile_changes_user_open (user_id, undone_at, id)
) ENGINE = InnoDB
  DEFAULT CHARSET = utf8mb4
  COLLATE = utf8mb4_unicode_ci;

-- 17. Administrative action audit log supporting safe compensating undo.
CREATE TABLE IF NOT EXISTS admin_actions (
    id               INT      NOT NULL AUTO_INCREMENT,
    admin_id         INT      NOT NULL,
    target_user_id   INT      NULL,
    action_type      ENUM(
                         'APPROVE_SELLER', 'REJECT_SELLER', 'CREATE_CARRIER',
                         'BAN_USER', 'UNBAN_USER', 'RESOLVE_REPORT',
                         'CREATE_CAMPAIGN', 'UPDATE_CAMPAIGN', 'DEACTIVATE_CAMPAIGN'
                     )        NOT NULL,
    target_entity_id INT      NULL,
    before_snapshot  LONGTEXT NULL,
    after_snapshot   LONGTEXT NULL,
    is_undone        BOOLEAN  NOT NULL DEFAULT FALSE,
    created_at       TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_admin_actions PRIMARY KEY (id),
    CONSTRAINT fk_admin_actions_admin FOREIGN KEY (admin_id) REFERENCES users (id),
    CONSTRAINT fk_admin_actions_target FOREIGN KEY (target_user_id) REFERENCES users (id),
    INDEX idx_admin_actions_admin_undo (admin_id, is_undone, id)
) ENGINE = InnoDB
  DEFAULT CHARSET = utf8mb4
  COLLATE = utf8mb4_unicode_ci;

START TRANSACTION;
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (1,'admin','pbkdf2_sha256$600000$IrQRYs7PJCT4LLlVjgO4Ww==$GfBos6dpy1zckt0xC1phGihZtwhQcaF8qRtPN+xDN7Y=','Ece','Çelik','Ece Çelik','admin@example.invalid','ADMIN','NONE',NULL,0,0,0,0,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (2,'sell','pbkdf2_sha256$600000$NDhg8t0NNGoLZIf33MOtLg==$lVDuG9gnyoqAUbVYuX7MwScSKcjl7yP1ikEmN/3Wf3c=','Arda','Yıldız','Arda Yıldız','sell@example.invalid','SELLER','APPROVED','Ada Tasarım',0,0,0,0,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (3,'carrier','pbkdf2_sha256$600000$n/MTc0Vf9Sxhb8IrfjcM/A==$eo5EUR9lsLsmqiuPOWzhfRZYzrPLl4fwNkfkrSjgu30=','Ekin','Öztürk','Ekin Öztürk','carrier@example.invalid','CARRIER','NONE',NULL,0,0,0,0,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (4,'carrier2','pbkdf2_sha256$600000$S2UuCH33XLkHuyZlymoNbw==$39P9ShaPaeD7YPXxfK7c1p3hDkugIXVhziv3nW3vahI=','Sarp','Demir','Sarp Demir','carrier2@example.invalid','CARRIER','NONE',NULL,0,0,0,0,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (5,'studio','pbkdf2_sha256$600000$7bS6xx+ZraKmlUqPX6K7OQ==$GeAowC0WOF5+Y1/TCYI5zEnLy7d4BFkjFcG2Yf4MMgA=','Defne','Kılıç','Defne Kılıç','studio@example.invalid','SELLER','APPROVED','Kuzey Atölye',0,0,0,0,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (6,'cust','pbkdf2_sha256$600000$yYaHObNPqR9tGRhBrzz1yA==$/8Ds6MkSctr+NdG3PXcvwdNUu76xv5dbgrv6yHj8pXs=','Ayşe','Şen','Ayşe Şen','cust@example.invalid','CUSTOMER','NONE',NULL,460,540,10,10,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (7,'buyer02','pbkdf2_sha256$600000$fCCuPwAOIYkJ+uXIonDcAQ==$6bjWSp/YjyfWM2t6gZiG7dz2LfX1r4EdDwpDnQvwQzs=','Can','Kaya','Can Kaya','buyer02@example.invalid','CUSTOMER','NONE',NULL,1000,4164,15,15,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (8,'buyer03','pbkdf2_sha256$600000$x13RGqV5zBANVoS9OZK1DQ==$+XyOLepidF0YnE4JgW7KGBSRRAU1yAPo7P8W1+Et/bY=','Elif','Tuna','Elif Tuna','buyer03@example.invalid','CUSTOMER','NONE',NULL,1000,1092,20,20,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (9,'buyer04','pbkdf2_sha256$600000$bhj8kwLEGXdloETjz5azVw==$73naV/tLsgY7NfjmbGcaJorLsLS8TXan8k8ark4d8xE=','Oğuz','Aydın','Oğuz Aydın','buyer04@example.invalid','CUSTOMER','NONE',NULL,896,104,25,25,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (10,'buyer05','pbkdf2_sha256$600000$zFH8gecQkvf2qa7Ht+Maxw==$BB90DpPbmaA4UFaWRLl9jml4YS6LSuGTLB+oO8moiTM=','Duru','Yılmaz','Duru Yılmaz','buyer05@example.invalid','CUSTOMER','NONE',NULL,1000,186,30,30,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (11,'buyer06','pbkdf2_sha256$600000$y2LnXAeAT9i42zT6R8uQzw==$5S8mmCeha+0mXifOOM9UHbh8ZfHPTxXGSSo5fJ5N6o4=','Efe','Polat','Efe Polat','buyer06@example.invalid','CUSTOMER','NONE',NULL,1000,1140,35,35,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (12,'buyer07','pbkdf2_sha256$600000$fabf2UhT1RWIG3WCkTJ97Q==$HDNw7ouDs9Dn9c/fInFbxwgkTRhMJ3M8lGJDO/o8Rck=','Nil','Öz','Nil Öz','buyer07@example.invalid','CUSTOMER','NONE',NULL,196,804,10,10,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (13,'buyer08','pbkdf2_sha256$600000$AAOz+tx01ku3KgXe/mtiLg==$PPm5dy1Lxt2PEb7sDTUMwk6YOh23jGTvfxjKtNWyD1k=','Ezgi','Işık','Ezgi Işık','buyer08@example.invalid','CUSTOMER','NONE',NULL,1000,588,15,15,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (14,'buyer09','pbkdf2_sha256$600000$XUJZ2LWXwtXC3OEiZiahXQ==$F0WIYZ9yiL+1uxJ20Vq2njfYvgy77k0qY+j2yLAeV6k=','Işıl','Ünal','Işıl Ünal','buyer09@example.invalid','CUSTOMER','NONE',NULL,1000,1056,20,20,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (15,'buyer10','pbkdf2_sha256$600000$Fig/A+UbUAdACYHYBVXDLA==$lnXpgxtkdGXbeIan1Gj0mx37E1gs95YeZjRl6VZqA0U=','Alp','Çelik','Alp Çelik','buyer10@example.invalid','CUSTOMER','NONE',NULL,836,164,25,25,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (16,'buyer11','pbkdf2_sha256$600000$PJuDLJGiPpC/F+/Imus1uw==$cr5JWwJBNzmpJ3Or6Qh5yKJm8Gpr4roFyCrL3CmUl8o=','Ece','Yıldız','Ece Yıldız','buyer11@example.invalid','CUSTOMER','NONE',NULL,1000,150,30,30,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (17,'buyer12','pbkdf2_sha256$600000$Er5tMTwN0ozrqmspfyLMyg==$sIFzUz8BcXQ4rF08x45jqxRyHqan6JmBtHRnOjkUVNs=','Arda','Öztürk','Arda Öztürk','buyer12@example.invalid','CUSTOMER','NONE',NULL,1000,14904,35,35,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (18,'buyer13','pbkdf2_sha256$600000$PhrB+c2t6maVcNdN7033ug==$W41qSw6MPAWgH1nSVdQu3r1TzSmJfnc/xAsDqePmcJE=','Ekin','Demir','Ekin Demir','buyer13@example.invalid','CUSTOMER','NONE',NULL,1000,1188,10,10,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (19,'buyer14','pbkdf2_sha256$600000$ksyUY32ZQigwbrP+a7659g==$kVsynWF6U6jRpmX2tQu4pU+g9+PqVZ/+oRvKX5f3hWQ=','Sarp','Kılıç','Sarp Kılıç','buyer14@example.invalid','CUSTOMER','NONE',NULL,1000,552,15,15,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (20,'buyer15','pbkdf2_sha256$600000$0HiJ5Wgwd1r6TRRxyubkrg==$zYww4FzfRynmI8783umH2e1c+xSsowxOuFMxQ21pug4=','Defne','Şen','Defne Şen','buyer15@example.invalid','CUSTOMER','NONE',NULL,1000,4176,20,20,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (21,'buyer16','pbkdf2_sha256$600000$HaXWPjSaA5MgrosUFU4fIw==$ciia+hArowKSN3WsbeU14ojnNTLwUKPjbgPEw8XgVY4=','Ayşe','Kaya','Ayşe Kaya','buyer16@example.invalid','CUSTOMER','NONE',NULL,872,128,25,25,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (22,'buyer17','pbkdf2_sha256$600000$sQCQ2I8ieClZ3WAHbB8OhA==$SymIxfsijsan376eS1UcDOasPF5GacIDVFC+F3bwxIA=','Can','Tuna','Can Tuna','buyer17@example.invalid','CUSTOMER','NONE',NULL,1000,116,30,30,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (23,'buyer18','pbkdf2_sha256$600000$iqJvbZDWPqDTDaabVYsVyA==$yq/BwhkEQ5behXXeQ3M8fFLqkLUzZVB3bPGJ0cS9sDM=','Elif','Aydın','Elif Aydın','buyer18@example.invalid','CUSTOMER','NONE',NULL,1000,198,35,35,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (24,'buyer19','pbkdf2_sha256$600000$frT2jbjEzD/Kiw9T7OydQg==$0pu7Sw+NGGxQT0r4VlpOFBGYs8ACd3znVwDr9hlT9/4=','Oğuz','Yılmaz','Oğuz Yılmaz','buyer19@example.invalid','CUSTOMER','NONE',NULL,1000,1152,10,10,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (25,'buyer20','pbkdf2_sha256$600000$hZ/lldTGR1vP/ccElxcYPA==$/dR+PAqmc98cP51yTn0x39Zw1KBMfVqQIkukkRv1m5w=','Duru','Polat','Duru Polat','buyer20@example.invalid','CUSTOMER','NONE',NULL,1000,816,15,15,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (26,'buyer21','pbkdf2_sha256$600000$7FSsc1Sttovqgjjgef0EoA==$q+VFErbGaLOCzcgmduuUHlKgrehbL5KMLxLUv4op7BY=','Efe','Öz','Efe Öz','buyer21@example.invalid','CUSTOMER','NONE',NULL,1000,4140,20,20,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (27,'buyer22','pbkdf2_sha256$600000$J02F3dxjdqmbVVvUHLtWEA==$oJSzaGTjmS5KqUReUE2J7PyEh6JVva/isMoRtwthb4E=','Nil','Işık','Nil Işık','buyer22@example.invalid','CUSTOMER','NONE',NULL,1000,1068,25,25,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (28,'buyer23','pbkdf2_sha256$600000$yAwcjzE4als8quWEcFxwgw==$ipTd9KVM/xqdHBxGiLhaHS59ERFSJYZ7xgqR2dfyunE=','Ezgi','Ünal','Ezgi Ünal','buyer23@example.invalid','CUSTOMER','NONE',NULL,1000,156,30,30,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (29,'buyer24','pbkdf2_sha256$600000$c0ToFrEQ7qivHTbDGTMxRw==$Esx4Eu0BAmRM+pBxF9TTZImmOPuHgM9nBxq2C+l3RwU=','Işıl','Ateş','Işıl Ateş','buyer24@example.invalid','CUSTOMER','NONE',NULL,1000,162,35,35,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (30,'buyer25','pbkdf2_sha256$600000$brb6M76kIX1vHXNvvCk5fg==$z2xoeKlyNRMGDz18avdods9gjOzet/UP8pbrZGmf/nw=','Alp','Yıldız','Alp Yıldız','buyer25@example.invalid','CUSTOMER','NONE',NULL,1000,14916,10,10,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (31,'buyer26','pbkdf2_sha256$600000$LDpVTbJd6Pa7PfRUYeUoWg==$h1+3+X6VbjTxfFlbRBQXCpw7Lh/WkxBO7jXBgFxhv/Y=','Ece','Öztürk','Ece Öztürk','buyer26@example.invalid','CUSTOMER','NONE',NULL,1000,780,15,15,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (32,'buyer27','pbkdf2_sha256$600000$8hiiYB6K+Q3Xp+SBGCQBLQ==$TpvZTIzWz0cljmBao1+cTF++HjAJYz3VHAvm6YO2FV8=','Arda','Demir','Arda Demir','buyer27@example.invalid','CUSTOMER','NONE',NULL,1000,564,20,20,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (33,'buyer28','pbkdf2_sha256$600000$7YM92nRB7tv4YSN0qc+NHQ==$2btq2AMPkmnkkFzlG0O1C4I2MtoYw2aO334r0GJU8VA=','Ekin','Kılıç','Ekin Kılıç','buyer28@example.invalid','CUSTOMER','NONE',NULL,1000,4188,25,25,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (34,'buyer29','pbkdf2_sha256$600000$bh+RcT9Zx/BSsBpa+aKT6g==$CIOeuox0qWWPxsmS+h0NgWXHR4e7scDdqK1dn3jHi9g=','Sarp','Şen','Sarp Şen','buyer29@example.invalid','CUSTOMER','PENDING','Kıyı Kitap',1000,140,30,30,'2026-07-03 12:00:00');
INSERT INTO users (id,username,password_hash,name,surname,full_name,email,role,seller_status,store_name,wallet_balance,loyalty_spend_total,lifetime_points,spendable_points,created_at) VALUES (35,'buyer30','pbkdf2_sha256$600000$xgmJsnh/WaLKbyssHytF6g==$Xgjj917xiACPGKroBM8drNCMcGpJjT5YJ6OD4lJLhxw=','Defne','Kaya','Defne Kaya','buyer30@example.invalid','CUSTOMER','PENDING','Şehir Dekor',1000,128,35,35,'2026-07-03 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (1,2,'Ada Okuma Lambası','Ada Okuma Lambası • Yeşil','HOME_AND_FURNITURE',450,20,9,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c0000051c4944415478daeddd3d6e534d1480e163e40d44a991522065079429a0a276856858400a76107b07142c80065165092044991d20a5889cd220e41d5020a5701c3b86fb3367e6792a84f82434df7d39f7cec4d793e57a15404e4f2c010818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c08181030081810302060103020606070534bd0b8172f5f6ffcced72f9f2d4b1693e57a651574bb9592dd4293b5dec7ff31044c71f56a58c0e4ae57c3022677bd1a1630b9eb7de83f9f2de656351c2391c846b4b3c5fcf242c6e118897227f0d1d9e9ee3fa061015356bd7ba3d5b080292be043a3d5b0801939e0ff8c56c30266e880bb8d56c3e11889a8749b1a01a361048c86058c07600d874d2cc6da7c1e2ce0b0a7650233e20f3f9bc302a6e97a352c606af8f49f863d03d34dba033f037b1e3681a9a15e7358c0a47f69868605cc967413bd2356c302e6e0c15bd41b9e352c600e78397b81ef67d7b080dd36e7fe6a050d0bd8e03da0de0283d1b080d59bfb6b8d342c60f52678e8d5b0803df456fb7d821a16b0dbe6dcdf06aa6101bb6d0eeff110306e9b352c604aba6d4e14868605ac5e7358c078e8d5b080f1d0ab61011bbc6dd5ab6101bb6dd670782716e9076f050d789f9609ecb6d91c1630ead5b080f1d0ab61013b2bd2b08071dbace1b00b4d47b7cd2ef7b02f6d02bb6d36875b30b5043d5d4c7723c26d737fcb6e0ebb85ee770efcfefe63dc74ab9f548d37ec16badf36f67e9f98c1eb5f2801177dddec6858bd1a1670822b666bc3ead5b067e04cd7caddf3f060e9d67d59dbc10abbd0c33378152be094b76a4767a72e41c50a18c522600af0edd5cfbfbff8f5fc83d51030698add707c75ae610153dc16f443c5226032cdd8bd0c610163c60a98d8b54dfacfb7a6d56cb12a56c0e43bdd39be3ab714026e7408e71abfce6305ace138e853c131ea16b46205ace152ea556cf834129dbf9163c88f31dcff8b75526caf8fc1ce904ce071e6d8d68c471fbc66ac094c74fbe2d80a3e4bd8d310367ec31b3940c0840feb0f3c2a8d5f0157f5d52a4d35ac5e011bc2591b56af800de1ac0dab57c0646d58bde118c97952243c5b926ef8410eca1cc53b4ad6ad095ccf10f676683c03dbca42c084f324048c218c800101e7b88b3684113008185b590898b09585800d6110b0218c800101bb8b3684113020605b590898b09585800d6110b0218c800101e33c09010302b6958580095b5908184318011bc220601030ce93103020605b590898b0958580318411b0210c020601e33c09010302b6958580095b590818431801630823601030ce93103020605b5920e0b0958580318411308630020601e33c09010302368441c0612b0b01630823600c61040c08d87912a94d96eb955578a4d9626e11eebbbcb02c0296ae8c710bad5eab24605c97d64ac080808d142b868019c8edf5cdedf58d7518c6d412ecb8102d4239abf7f4d989556d3a604136f5bfaf91e0eb3907eea9cf779f3e8ae7f1debf799be5af5a47e153a162a4e70d3bc1041ebd5843b8bef15bcda02e37e0a226ad86dbacb7fc924b0cb8d89b6419b7996ec9190b18042c63a42b6025a3dbcacf81f58cf3613fc881504fc24f62291c7d0a58f00852c0fe45d09b8081f0817e40c0808041c08080010183802d010818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c020652f803b6e15a256e4b34620000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (2,5,'Kuzey Okuma Lambası','Kuzey Okuma Lambası • Kiremit','HOME_AND_FURNITURE',460,20,10,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c0000051e4944415478daedddbd6e134d1480e1e3c8056d2a0aaec10d15ca357005d496a0a0a5b052a314b41444ca65700d2ed36ceb3692bb94a688220aa408398e7f22ef7aceccf35408f14968bf7d39b333f17ab45a2e02c8e9cc250001030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0206040c0c6eec12346ef2f1cbdaef74bf7fb92c598c56cb85aba0db8d946c094dd67af7ff630898e2ead5b080c95daf86054cee7a352c6072d7fbd27f3e9f4d5dd5708c44226bd1ce67d38bab1b97251c2351ec04be9e3c6cff031a163065d5bb335a0d5b42539643a3b596163089a3d5b080c91dad86c3311251ef36350246c308180d0b98487e86d4df03b086c339307d1fff0e1670381f368139e10f3f9bc302a6e97a352c606af8f49f863d03739c74077e06f63c6c025343bde6b08049ffd20c0d0b980de9267a47ac8605ccc183b7a8373c6b58c01cf072f602dfcfae61015b36e7fe6a050d0bd8e03da0de0283d1b080d59bfb6b8d342c60f52678e8d5b0803df456fb7d821a16b06573ee6f03d5b0802d9bc37b3c048c65b386054c49cbe644616858c0ea3587058c875e0d0b180fbd1a16b0c1db56bd1a16b065b386c33bb1483f782b68c0fbb44c60cb667358c0a857c302c643af8605ecac48c302c6b259c361179a232d9bddee615fda04b66c36875b3076097aba999e468465737f97dd1cb684ee770e7ceec6a74db7fa49d578c396d0fdb6b1f3fbc40c5eff4209b8e8fb664bc3ead5b08013dc311b1b56af863d0367ba579e9e87074bb7eedbda0e56d8851e9ec1ab5801a75caa5d4f1edc828a15308a45c014e0c3a7b7ff7e7136f9ee6a089834c5ae79ec2e352c608adb827ea958044ca619bb93212c60cc580113dbb6495fbd34ad668b55b10226dfe9ce6377e95208b8d1219c6bfc3a8f15b086e3ff9f82eea2e82d68c50a58c3afff4cbf194bf8345294fd468e213fc6f0fc2f7694627b7d0c768664029f668e6dccf8e483d78c358189e3be38b682cf12f634848d5f6fe40001133eac3ff4a8347e055cd557ab34d5b07a056c08676d58bd023684b336ac5e0193b561f5866324e74991f06c49bae107392873146f2959b726703d43d8dba1f10c6c2b0b0113ce93103086300206049c63156d0823601030b6b21030612b0b011bc220604318010302b68a3684113020605b590898b09585800d6110b0218c800101e33c09010302b6958580095b5908184318011bc220601030ce93103020605b590898b0958580318411b0210c020601e33c09010302b6958580095b590818431801630823601030ce93103020605b5920e0b0958580318411308630020601e33c09010302368441c0612b0b01630823600c61040c08d87912a98d56cb85abb0a7f96cea223c777175e3220858ba32c6125abdae9280715fba560206046ca4b862089861dcdedddfdeddbb0ec318bb045b6e4417a19cabf7feddb9abda74c0826cea7f5f23c1d7730edc539f7f7e7e13cffede7cfd91e5af5a47e163a162a4e70d3bc1043e79b186707de3b79a415d6ec0454d5a0db7596ff925971870b18b6419b7996ec9193b4672a71276a16d5661f60a58c9e8b6ee73603de37cd80f7220d473cfc00a479f02163c8214b07f11f42660207ca01f103020601030206040c0808041c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c08181030081810302060103090c35ffd325189242561070000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (3,2,'Yel Okuma Lambası','Yel Okuma Lambası • Mavi','HOME_AND_FURNITURE',470,20,11,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c0000051b4944415478daedddaf8e135114c0e15352bf6fb08117585183c322306b70cdba8667a84021f619481dd9072021082c284cc5bec06e107515c83a04c92674bbfd4767e69e3bdfa708591272e98f73e74e3b1d2c96ab00727a660940c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c0808001018380010103ad1b5a829e7bf5facddaef7cfff6d5b26431582c575641b71b29d9169aacf5eeff630898e2ead5b080c95daf86054cee7a352c6072d7fbd41f1f4f675635dc462291b568c7d3d9cdf5c4b284db48143b81cf4797db7f40c302a6ac7a7746ab61015356c08746ab6101d371c0ff19ad86054cdb019f365a0d87db4844a5c7d408180d2360342c605c006b58c0b4976e876f63d6b080e9eccdcf1a1630bdae57c302a6864fff6958c024b8e8d5b0806970f0b67604ad610153e14333342c608edc3617f28c580d0b9883076f514f78d6b08039e0e1ec053e9f5dc302b66dcefdd50a1a16b0c17b40bd0506a36101ab37f7d71a6958c0ea4d70d1ab6101bbe8adf6fb04352c60dbe6dcdf06aa6101db3687e7780818db660d0b9892b6cd89c2d0b080d56b0e0b1817bd1a16302e7a352c6083b75ff56a58c0b6cd1a0e5f6e46fac15b4103be33cd04b66d3687058c7a352c605cf46a58c0ee156958c0d8366b389c4273a26db3977b389736816d9bcde13e185a82865e4c0f23c2b6b9b96537876da19b9d03bfe69fbb4db7fa49d5f3866da19b6d63e7f78919bcfe871270d1af9b2d0dab57c3024ef08ad9d8b07a35ec1a38d36be5e17ab8b574eb7e593bc10aa7d0ed3378152be0945bb5f3d1a597a062058c62113005f8f2f6c7df5ffc1e7db21a02264db16bcee6571a1630c51d413f552c0226d38cddc910163066ac80896dc7a4476f4dab396255ac80c97777e76c7e652904dcd3219c6bfcba1f2b600dc7bfef829e947c04ad58016bf8f8cff49bb1844f2345d94fe468f3630c8fff622729b6d1cb60f7904ce06ee6d8c68c3b1fbc66ac094c9cf6c1b1157c96b0a1216cfc8627728080091fd66f79541abf02aeeaab557ad5b07a056c08676d58bd023684b336ac5e0193b561f586db48ee2745c27b4bd20d6fe4a0cc51bca564dd9ac0f50c614f87c635b0a32c044cb89f84803184113020e01cbb6843180183807194858009475908d81006011bc2081810b05db4218c8001013bca42c084a32c046c0883800d61040c0818f793103020604759089870948580318411b0210c020601e37e12020604ec280b01138eb21030863002368441c02060dc4f42c080801d652160c2511602c61046c018c20818048cfb49081810b0a32c107038ca42c018c208184318018380713f09010302368441c0e1280b01630823600c61040c08d8fd24521b2c962babb0a7f17466111ebbb99e5804014b57c6d842abd72a0918af4b6b256040c0468a1543c0b4e3eefef6eefed63ab4636809b6bc102d4239abf7e2f98555ed75c082ecd53f5f4f82afe73e70437dbefff8533cfbfbf0ee6596bf6a1d850f858a919e37ec0413b8f3620de1fac66f3583badc808b9ab41aee67bde5975c62c0c56e9265dccf744bce58c0206019235d012b19dd567e1f58cfb83fec8d1c08f5c23bb1148e3e052c78042960ff23e84dc040f8403f206040c0206040c0808001018380010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206020873f4d635a46df302de80000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (4,5,'Güneş Okuma Lambası','Güneş Okuma Lambası • Toprak','HOME_AND_FURNITURE',480,20,12,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c0000051b4944415478daedddaf6e145114c0e1b36405aa2f8044121cd82a0ccf4010cd4a1449f58ad5242864b38ab740615b4710157d874d5537a9c090866cb7fb8f9d997beefd3e49202197f971eedce9ce8e968beb00727a660940c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c0808001018380010103bd1b5b82c6bd7af769e5577efff86659b2182d17d75641b76b29d9169aacf5eefedb1030c5d5ab610193bb5e0d0b98dcf56a58c0e4aef7a93f3e9f4dac6a788c44222bd1ce6793b3e98565098f912876029f9fde6dfe0d1a163065d5bb355a0d0b98b202de375a0d0b988103fecf68352c60fa0ef8b8d16a383c46222a3da646c0681801a36101e30658c302a6bf7407fc31660d0b98c17ef859c302a6e97a352c606af8f49f86054c829b5e0d0b980e076f6f47d01a163015be3443c302e6c06d7321ef88d5b080d97bf016f586670d0b983d5ece5ee0fbd9352c60dbe6dc5fada061011bbc7bd45b60301a16b07a737fad918605acde0437bd1a16b09bde6abf4f50c302b66dcefd6da01a16b06d73788f8780b16dd6b0802969db9c280c0d0b58bde6b08071d3ab6101e3a657c3023678dbaa57c302b66dd670f87233d20fde0a1af09d6926b06db3392c60d4ab6101e3a657c302f6ac48c302c6b659c3e1149a236d9b5deee15cda04b66d36875b30b6041d5d4c0f23c2b6b9bb6537876da1bb9d035f7e3e1f36ddea2755e30ddb4277dbc6d6ef133378fd0f25e0a2af9b0d0dab57c3024e70c5ac6d58bd1a760f9ce95a79b81fee2dddba2f6b2758e114ba7f06af62059c72ab767e7ae71254ac80512c02a6001fdfbff87b21be9d590d0193a6d815f797530d0b98e28ea09f2a16019369c66e65080b183356c0c4a663d283b7a6d51cb12a56c0e47bba737f39b514026e7408e71abf9ec70a58c3f1ef4f419f45d147d08a15b0860fff4cbf194bf8345294fd468e3e3fc6f0f82f7694623bbd0df60cc9041e668eadcd78f0c16bc69ac0c4715f1c5bc167093b1ac2c66f7823070898f061fd9e47a5f12be0aabe5aa5a986d52b6043386bc3ea15b0219cb561f50a98ac0dab373c46f23c29123e5b92ae1fe4a0d051bca164dd9ac0f50c616f87c63db0a32c044c789e84803184113020e01cbb6843180183807194858009475908d81006011bc2081810b05db4218c8001013bca42c084a32c046c0883800d61040c0818cf93103020604759089870948580318411b0210c020601e37912020604ec280b01138eb21030863002368441c020603c4f42c080801d652160c2511602c61046c018c20818048ce749081810b0a32c107038ca42c018c208184318018380f13c09010302368441c0e1280b01630823600c61040c08d8f324521b2d17d7566147f3d9c4223c7636bdb0080296ae8cb18556af551230ae4b6b256040c0468a1543c0f4e3eae6f6eae6d63af4636c09365c8816a19cd57bf3f2c4aa361db0209bfae76b24f87a9e0377d4e7afef9fc5b3bbd71fbe66f9abd651f858a818e979c34e3081072fd610ae6ffc5633a8cb0db8a849abe136eb2dbfe412032e76932ce336d32d39638f915ca9845368875598bd025632baadfb39b09ef17cd80f7220d413f7c00a479f02163c8214b0ff11f42660207ca01f103020601030206040c0808041c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c08181030081810302060103090c31fd1024c1017228ee50000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (5,2,'İnci Okuma Lambası','İnci Okuma Lambası • Erik','HOME_AND_FURNITURE',490,20,13,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000005194944415478daeddd2f6f535118c0e1b7ac9f02393105a6df018922b859669b342188e90a4c9359348ea026f90e339b9a20c1acbaf524089285745dffd17bef79cf7d1e45c848c8a13fde73cf6d6f07cbf922809c5e58021030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0206040c040eb8696a0e7466fdfadfccecdf577cb92c560395f5805ddaea5645b68b2d6bbfb8f21608aab57c3022677bd1a1630b9ebd5b080c95def737f7c369e5ad5701b894456a29d8da793ab4bcb126e2351ec043e3f1d6dfe010d0b98b2eadd1aad86054c5901ef1bad86054cc701ff67b41a16306d077cdc68351c6e2311951e532360348c80d1b0807101ac6101d35eba1dbe8d59c302a6b3373f6b58c0f4ba5e0d0b981a3efda7610193e0a257c302a6c1c1dbda11b486054c850fcdd0b0803970db5cc83362352c60f61ebc453de159c302668f87b317f87c760d0bd8b639f7572b6858c006ef1ef516188c8605acdedc5f6ba46101ab37c145af8605eca2b7daef13d4b0806d9b737f1ba886056cdb1c9ee321606c9b352c604ada36270a43c30256af392c605cf46a58c0b8e8d5b0800dde7ed5ab6101db366b387cb919e9076f050df8ce3413d8b6d91c1630ead5b08071d1ab6101bb57a4610163dbace1700acd91b6cd5eeee15cda04b66d3687fb6068091a7a313d8e08dbe6e696dd1cb6856e760e7cfd79d36dbad54faa9e376c0bdd6c1b5bbf4fcce0f53f94808b7edd6c6858bd1a16708257ccda86d5ab61d7c0995e2b8fd7c3ada55bf7cbda095638856e9fc1ab5801a7dcaa9d9f8ebc04152b60148b8029c0c70fbffefee2f7ab2f5643c0a42976c5c9dd8586054c7147d0cf158b80c93463b73284058c192b6062d331e9c15bd36a8e58152b60f2dddd39b9bbb01402eee910ce357edd8f15b086e3df77414fa2e82368c50a58c3877fa6df8c257c1a29ca7e22479b1f6378fa173b4ab18d5e06bb8764027733c7d666dcf9e035634d60e2b80f8eade0b3840d0d61e3373c9103044cf8b07ecba3d2f81570555fadd2ab86d52b6043386bc3ea15b0219cb561f50a98ac0dab37dc46723f2912de5b926e782307658ee20d25ebd604ae67087b3a34ae811d652160c2fd24048c218c800101e7d8451bc20818048ca32c044c38ca42c0863008d81046c08080eda20d61040c08d8511602261c6521604318046c08236040c0b89f848001013bca42c084a32c048c218c800d6110300818f793103020604759089870948580318411b0210c020601e37e12020604ec280b01138eb21030863002c61046c02060dc4f42c080801d658180c3511602c61046c018c20818048cfb49081810b0210c020e475908184318016308236040c0ee2791da60395f58851dcdc6538bf0d4e4ead2220858ba32c6165abd5649c0785d5a2b0103023652ac1802a61db70ff7b70ff7d6a11d434bb0e1856811ca59bdd72fcfac6aaf031664affef97a127c3df7811beaf3c7e76fe2d9dd9b4fefb3fc55eb287c28548cf4bc612798c09d176b08d7377eab19d4e5065cd4a4d5703feb2dbfe412032e76932ce37ea65b72c6020601cb18e90a58c9e8b6f2fbc07ac6fd616fe440a867de89a570f42960c1234801fb1f416f0206c207fa010103020601030206040c0818040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0818040c0818103008181030206040c0206040c08080010183800101030206010339fc0112445cf3cbf3332d0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (6,5,'Ada İkili Kanepe','Ada İkili Kanepe • Yeşil','HOME_AND_FURNITURE',3450,20,14,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004624944415478daedddb18a134118c0f1c99217106c050bc137b852442bebabac2c7d823bb04aae12f4092cadae4a6da588a56f2058482c2348dec0c2e6380fb3b7bb49e69beff7eb0439d899f9efec26bb77b3f5765380983a43000206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c0818103008181030206048679eea684f2f96a63c83d522cb44cfd6db8d6e51b280758b92dd03ab17eb21f30e2c5df26cc59d7ab1150bd8dc609d08d8ac60b5240c58bde45c339d9940c30206046cfbc5fa2969be071e39fa5fdfbe097ae02767e7fbf8b1690724ee97c3b95e6688be4cff3d84494a3620c5db48d23de2110d5eb506c43d7098ebe7f616ebc84333200ddc0977f6de9c076840ecc0e632ea611a100187b97e4eb258fb1fac0169e92aba337fa90ed980d88101013bf51efcc00d88800101030276fddcfff00d88800101030206040c0206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0c362f61ff6ee8ff9d9c9d27ff55e65c5b0f53adbdd56229e043fc81d6bf732663e9ee63a1569271d76abdfb9b3f32d75bdb1f04efdaae57c3ea8dbb6e7d8805c5a7d0a581d3984dd8f6dbe4266c07063b30206040c0206040c0943a3e83f539bc8001010302e6b6cf30b88a163020608ef408a14d58c0c47e0058c30226f6e3fb1a1630b15fbed1b080bd5f16fbd00c48f14bed22ce6b4bbf256be44a3520020e3cc77117eeb4cbd48008d8ac1b10dc0303020601030206040c94cc9f427f7ef6abed037cfce1aed118361a02a69633d4ce85db7cba2ea169f64243bd02266ac3ea153020600ebe09db7e050c0818103020601030206040c0dcf04065926783050c0898fa5ec4b109176f2379bfcc2014af8eda81c1794ac0e01e181030206040c0206040c0808081da025e2d96a681a08ebe7aedc06007b60963fbcdbc036b18f50e305b6f37558dcbe9859299d2ef2fdf4a29771e3d6c72b3a92ee0319e3c7d7ef59f13ce19a1ebbdead3c74bf7c051278fe4f5162ff427bf7c42ba02ae683a1bbba0cae6da4d53f13512206040c0808041c080800101030286e2410e7af9f9fd479e83bdf7e0be1917b0de8c9e3342c9f23652b9e5b375efdfbdb602a27bf1f255ffffdcde93b373a77c725e17b4b1a5c7db817786daf3946cfbcdb609f79cf15861070878c0d6ba7346d59bade1c1335e79cff5063cfe92f8c649956eb68ca79af13a4bae316077b3145f8f150f7240f135927d185c422b19ddfa1a49cf7808b4c527b1844dc267335b7b9452e1a47a763a51c08217a4807146d09b8081e2410e1030206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0818040c0818103008181030206040c0206040c0c0687f00f1f77f7deb87eb7b0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (7,2,'Kuzey İkili Kanepe','Kuzey İkili Kanepe • Kiremit','HOME_AND_FURNITURE',3460,20,15,3,'SECOND_HAND',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c0000045f4944415478daeddd316e13411480e1f1ca17a0a2e00c69a8904bda70021a1a4be10a3e81af402437349c00da9411559ab46e914c45e9868282260a11deecaeed79f3beaf4342917666fe9d5d7b3799ed77db02c4d419021030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c080800101433af354477bbb5a9af20c16eb4d92239ded775bdda26401eb1625bb07562fd643e61d58bae4d98a3bf5622b16b0b9c13a11b059c16a4918b07ac9b9663a338186050c08d8f68bf553d27c0f3c72f4df6ebe053df09be5e5317e6cda0189fbe570ae9719a22fd37f0f6192920d48f1369274cf78448357ad01710f1ce6fab9bdc53af2d00c480377c29dbd37e7011a103bb0b98c7a980644c061ae9f932cd6fe076b405aba8aeecc5faa433620766040c04ebd273f7003226040c080805d3ff73f7c03226040c0808001018380010103020601030206040c0818040c0818103008181030206040c0206040c080800101838001010383cd4bd8bf1bfa7f37cbcbe4bfca9c47eb61aab5b7586f047c8a3fd0fa77ce642cdd632cd44a32ee5aadf778f347e67a6bfb83e05ddbf56a58bd71d7ad0fb1a0f814ba34701ab309db7e9bdc84edc0600706040c0818040c089852c767b03e871730206040c03cf7190657d1020604cc991e21b4090b98d80f006b58c0c47e7c5fc30226f6cb371a16b0f7cb621f9a01297ea95dc4796de9b7648d5ca90644c081e738eec29d76991a10019b7503827b6040c0206040c080808192f953e837ef5fb67d80dfbffc341ac34643c0d472863ab8709b4fd72534cd5e68a857c0446d58bd020604ccc93761dbaf800101030206040c0206040c0898271ea84cf26cb080010153df8b3836e1e26d24ef971984e2d5513b30384f0918dc03030206040c0818040c08181030505bc08bf5c63410d4d957af1d18ecc036616cbf9977600da3de0166fbddb6aa71b95d2d2d0e2674753f2fa55c5ffc6e72b3a92ee0312ede7d7cf8cf09e78cd0f53e74fff5937be0a89347f27a8b17fa935f3e215d0157349d8d5d5065f3e8a6a9f81a091030206040c0206040c08080010143f12007bddcfdf895e7605fbf7a61c605ac37a3e78c50b2bc8d549ef96cdde7ebb51510dd87ab55ffffdcde93b373a77c725e17b4b1a5c7db810f86daf3946cfbcdb609f79cf15861070878c0d67a7046d59bade1c1335e79cff5063cfe92f8c949956eb68ca79af13a4bae316077b3145f8f150f7240f135927d185c422b19ddfa1a49cf7808b4c527b1844dc267335b7b9452e1a47a763a51c08217a4807146d09b8081e2410e1030206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0818040c0818103008181030206040c0206040c0c0687f0064647e5f333d01a70000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (8,5,'Yel İkili Kanepe','Yel İkili Kanepe • Mavi','HOME_AND_FURNITURE',3470,20,16,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004654944415478daeddd316e13411480e1f1cae74070010a7a68525020241aba4888c24239824fe023209422424a9706095150d0404fc1054014ee7c007714345188f066776dcf9bf77d1d128ab433f3efecdabbc96cbdd91620a6ce108080010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818d299a73adad3e5b929cfe072b54872a4b3f566ab5b942c60dda264f7c0eac57ac8bc034b973c5b71a75e6cc5023637582702362b582d0903562f39d74c6726d0b0800101db7eb17e4a9aef81478efe97b7af831ef8c9d9c53e7e6cda0189fbe570ae9719a22fd37f0f6192920d48f13692748f78448357ad01710f1ce6fab9bdc53af2d00c480377c29dbd37e7011a103bb0b98c7a980644c061ae9f932cd6fe076b405aba8aeecc5faa433620766040c04ebd073f7003226040c080805d3ff73f7c03226040c0808001018380010103020601030206040c0818040c0818103008181030206040c0206040c080800101838001010383cd4bd8bf1bfa7f276717c97f953937d6c3546bef72b510f021fe40ebdf3993b174f7b1502bc9b86bb5defdcd1f99ebaded0f82776dd7ab61f5c65db73ec482e253e8d2c069cc266cfb6d7213b603831d1810302060103020604a1d9fc1fa1c5ec08080010173d767185c450b181030477a84d0262c60623f00ac610113fbf17d0d0b98d82fdf6858c0de2f8b7d6806a4f8a57611e7b5a5df923572a51a1001079ee3b80b77da656a40046cd60d08ee810101838001010302064ae64fa13fbefcd6f6013ebf7a6c34868d8680a9e50cb573e1369fae4b689abdd050af8089dab07a050c0898836fc2b65f01030206040c0818040c08181030b73c5099e4d960010302a6be17716cc2c5db48de2f3308c5aba37660709e1230b80706040c08181030081810302060a0b6802f570bd34050475fbd7660b003db84b1fd66de81358c7a0798ad37dbaac6e574796e7130a1dfdf3f9452ee3d7ad1e466535dc0633c79faecfa3f279c3342d77bddd7cf9fdc03479d3c92d75bbcd09ffcf209e90ab8a2e96cec822a9b1b374dc5d7488080010103020601030206040c08188a0739e8e5e7af1f790ef6c1fd87665cc07a337ace0825cbdb48e58ecfd6bd7fb7b202a27bf566d9ff3fb7f7e4ecdc299f9cd7056d6ce9f176e09da1f63c25db7eb36dc23d673c56d801021eb0b5ee9c51f5666b78f08c57de73bd018fbf24be7552a59b2de3a966bcce926b0cd8dd2cc5d763c5831c507c8d641f0697d04a46b7be46d2331e026df1492c6193f0d9ccd61ea55438a99e9d4e14b0e00529609c11f42660a0789003040c0818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c081810300818103030da1f298481836dccb7dc0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (9,2,'Güneş İkili Kanepe','Güneş İkili Kanepe • Toprak','HOME_AND_FURNITURE',3480,20,17,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004634944415478daeddd216f14411880e1b9cd09147f0089c4a251240d3f82904b4505960acc891a0458c489a621fc0842824263112790f80b8a73084c531a6ebbbb7737df7ccfe34848939d997767f76eb79d6d37eb02c4d419021030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c080800101433af354477b75716aca33582c2f931ce96cbb59eb16250b58b728d93db07ab11e32efc0d225cf56dca9175bb180cd0dd68980cd0a564bc280d54bce35d39909342c6040c0b65fac9f92e67be091a37ff6f673d0035f9d9fece3c7a61d90b85f0ee77a9921fa32fdf7102629d980146f2349f788473478d51a10f7c061ae9fdb5bac230fcd80347027dcd97b731ea001b1039bcba8876940041ce6fa39c962ed7fb006a4a5abe8cefca53a640362070604ecd47bf00337200206040c08d8f573ffc337200206040c081810300818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103030d8bc84fdbba1ffb73a3f49feabccb9b11ea65a7b8be5a5800ff1075affce998ca5bb8f855a49c65dabf5ee6ffec85c6f6d7f10bc6bbb5e0dab37eebaf52116149f4297064e633661db6f939bb01d18ecc0808001018380010153eaf80cd6e7f00206040c0898bb3ec3e02a5ac0808039d2238436610113fb01600d0b98d88fef6b58c0c47ef946c302f67e59ec433320c52fb58b38af2dfd96ac912bd5800838f01cc75db8d32e53032260b36e40700f0c0818040c0818103050327f0afdfcd983b60ff0e3a79f4663d86808985ace503b176ef3e9ba84a6d90b0df50a98a80dab57c0808039f8266cfb1530206040c0808041c08080010173cb0395499e0d16302060ea7b11c7265cbc8de4fd328350bc3a6a0706e72901837b6040c080800101838001010302066a0b78b1bc340d0475f4d56b07063bb04d18db6fe61d58c3a87780d976b3ae6a5cae2e4e2d0e26f4eeebbd52caab27bf9bdc6caa0b788c474f5f5effe7847346e87aaffbfee5bd7be0a89347f27a8b17fa935f3e215d0157349d8d5d506573e3a6a9f81a091030206040c0206040c08080010143f12007bd7cfbf12bcfc13e7e78df8c0b586f46cf19a164791ba9dcf1d9ba0fab375640742fce5ef7ffcfed3d393b77ca27e775411b5b7abc1d7867a83d4fc9b6df6c9b70cf198f15768080076cad3b6754bdd91a1e3ce395f75c6fc0e32f896f9d54e966cb78aa19afb3e41a0376374bf1f558f12007145f23d987c125b492d1adaf91f48c87405b7c124bd8247c36b3b54729154eaa67a713052c78410a186704bd0918281ee40001030206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c8cf607c2617d19d8e35ac20000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (10,5,'İnci İkili Kanepe','İnci İkili Kanepe • Erik','HOME_AND_FURNITURE',3490,20,18,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004634944415478daedddb16a144118c0f1b9e59ec246b0b0b3c97b585905042bb10c1c58c815e18a602104ae14ab806065e57ba4b1b3106cbcfaee092c6c420cde6677ef32df7cbf5f27486067e6bfb37bb79bcc769b6d0162ea0c010818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c08080219d79aaa3bd3cbb30e5192cd6cb24473adb6db6ba45c902d62d4a760fac5eac87cc3bb074c9b31577eac5562c607383752260b382d5923060f59273cd7466020d0b1810b0ed17eba7a4f91e78e4e89f7f390f7ae0abd3d5217e6cda0189fbe570ae9719a22fd37f0f6192920d48f13692741ff08806af5a03e21e38ccf5737b8b75e4a1199006ee843b7b6fce03342076607319f5300d8880c35c3f2759acfd0fd680b47415dd99bf54876c40ecc080809d7a8f7ee00644c080800101bb7eee7ff80644c08080010103020601030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206069b97b07f37f4ff56a7abe4bfca9c5beb61aab5b7582f057c8c3fd0fa77ce642cdd432cd44a32ee5aadf770f347e67a6bfb83e05ddbf56a58bd71d7ad0fb1a0f814ba34701ab309db7e9bdc84edc0600706040c0818040c089852c767b03e871730206040c0dcf7190657d1020604cc033d4268131630b11f00d6b08089fdf8be86054cec976f342c60ef97c53e340352fc52bb88f3dad26fc91ab9520d888003cf71dc853bed3235200236eb0604f7c0808041c0808001010325f3a7d06f5fff6afb003f7c7a6c34868d8680a9e50cb577e1369fae4b689abdd050af8089dab07a050c0898a36fc2b65f01030206040c0818040c08181030773c5099e4d960010302a6be17716cc2c5db48de2f3308c5aba37660709e1230b80706040c08181030081810302060a0b68017eba56920a8075fbd7660b003db84b1fd66de81358c7a0798ed36dbaac6e5f2ecc2e260429f7f5e97525e3e396972b3a92ee0314e9ebfb8f9cf09e78cd0f5de74fdedab7be0a89347f27a8b17fa935f3e215d0157349d8d5d506573eba6a9f81a091030206040c0206040c08080010143f12007bd7cfffd23cfc13e7bf4d48c0b586f46cf19a164791ba9dcf3d9baab8fefad80e85ebd79d7ff3fb7f7e4ecdc299f9cd7056d6ce9f176e0bda1f63c25db7eb36dc23d673c56d801021eb0b5ee9d51f5666b78f08c57de73bd018fbf24be7352a59b2de3a966bcce926b0cd8dd2cc5d763c5831c507c8d641f0697d04a46b7be46d2331e026df1492c6193f0d9ccd61ea55438a99e9d4e14b0e00529609c11f42660a0789003040c0818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c081810300818103030da1fb3b58257894904390000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (11,2,'Ada Yan Sehpa','Ada Yan Sehpa • Yeşil','HOME_AND_FURNITURE',870,20,3,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004244944415478daedddb14e144100c7e1ff5dae2236c69ac4828437a0b4381ec18a8ac4c68616132ba132d1968686c4caca479082923730b130477921e612434d61632e6890db5b7666beafb230b0d9dddfcceedc723b9a2de601ca34b60b40c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c08080010183800101030206040c0206040c08185836b10bf85fcf2e0feeff9faf774eecb1f519cd16737b810e8bd5b380a9ad5b250b984ad295712c625141bd3dff2e01a35e0d0b18103075dc94ba0d16305dda989e55f9bb62159a166c3ed9f8fd8f9bf3573da47bf5ebc63e17301dd7fba70e4bbe73cad5b0805963c0abf47c9f8b64010b98fe02ee9c8063110b040c0818103020601030206040c0808041c08080010183800101030206040c0206e2ed84059beeee0d7c0bcfbf7e7698e22b75282eddd533f6953a2ea1d56b8311b018348c8041c0a65f1b8f8001010302060103028e079b86b1f1fd3f53e1290e018380a96e127ed866f739259a7e05ace1ee37b89faed49b66ff98e1e5f1d163fdea9f17df06be739ebed8eeea475d7efcb08e2ddc397c33b49df6e5dd91802b4f97ea1597f158bd50ee0936b673a1dcd3cc2216c42ab4711193b080010183800101030206040c0206040c0818041c7f2602e59d6c666030031b1731fd0a58c338c1e22b75c057eaa4c1d79479b7bd83e81e18bc9051c08e2b0898f8826e013b3340c080800101130b960206046c4826961b05ec9c40c08080010143ac7a0818046c3026161d050c08d8708e80010143ac7d081810b025e858b910302060033908181030b1102d6040c0066062fd42c02060433894636217c41b4ce3dd9f6660f532c8c351f73a8880d55bf64169fc2648c0ea7568041c9f2181800101c76748b4712d66068e4f2c1c1a013b5178b483d2f295948035ec70c4935815def63869300303028e25682c440b18040caea7040c08d853d0081810b05b265c9709181030aeaa040c081810707c86048dcfc096a063215ac08080c1b59580c10c0c0838562940c0608817707c868419180cd00206040c5417b02568040cb1102de058e1000183615ac02060205e2f9a265726aebeff68e7c4dadc7aae2e01ebcdde5bcb8830ddddabe356b9a1803f9dbed7a411c13d30143058bb842e6c245e3a66fbafdf3a8ff9c719f2b713a9acbbf749add74e7ae661f3f0d2f936f09e47b3c5dc3d0fa4cc75f521062c5d641c8b58503d97d0e0125ac9e856c07a46b195072c6c3cad5d61c00aa7c1bfa6682860c10b52c01811f42660201ee40001030206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040cacec163c8a5fdabbe9c0800000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (12,5,'Kuzey Yan Sehpa','Kuzey Yan Sehpa • Kiremit','HOME_AND_FURNITURE',880,20,20,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004194944415478daedddb14edb4000c7e17fa20c155b0706d467c8c2c8c85adea112428257409d2b5e012484c43bd095b16397ac59119118d84887aaea1e68a580637c77df37762896eddf9d7d719cd172310f50a6b15d000206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c0818040c0818103020601030206040c0c0aa895dc0bafeccbeae31454cbfd9639b335a2ee6f6021d16ab6701535bb74a163095a42b638b58d4506fcf7f4bc0a857c30206044c1d37a56e83054c97b6f6afaafc5bf120074d35fc747b28ddf81889827cd8de79fe8f1d96fc62b7bf1eeeed7933303dcd966bf56ca61530edde24138b58206040c0808001018380010103020601030206040c0818040c0818103008181030106fe418bae9c1c9c0b7707673ee30c54bed282eddb767fce24bed36cd4bed5c42abb7f80d46c062d0b08001019b7e6d3c0206040c0206040c08381e6cea7ee3fb7fa6c2531c02060153dd24fcbacdee734a34fd0a58c3dd6f703f5da937cd7e99e1c7e9d17bfde9e3d9d0bfc27531fdddd57fb57ff97d135b787bf479683b6defec52c095a74bf58acb78ac5e28f7041bdbb950ee6966110b6215dab8884958c0808041c08080010103020601030206040c028eaf894079279b1918ccc0c6454cbf02d6304eb078a50e78a54e1afc9932bf6def20ba07063fc82860c715044cbca05bc0ce0c1030206040c0c482a58001011b9289e546013b271030206040c010ab1e0206011b8c894547010302369c236040c0106b1f0206046c093a562e040c08d8400e0206044c2c440b1810b0019858bf103008d8100ee598d805f10ba6f1db9f6660f532c8c351f73a8880d55bf64169fc2648c0ea7568041c9f2181800101c76748b4712d66068e4f2c1c1a013b5178b783d2f295948035ec70c4935815def63869300303028e25682c440b18040caea7040c08d853d0081810b05b265c9709181030aeaa040c081810707c86048dcfc096a063215ac08080c1b59580c10c0c0838562940c0608817707c868419180cd00206040c5417b02568040cb1102de058e1000183615ac02060207e5e344dae4cfcbc7b6ce7c4dafdf4515d02d69bbdb79111617a7052c7ad7243015f5f9c69d288e01e180a18ac5d42173612af1cb32fc7a7ce63fe7386fceb442aebee7d52ebb5939e79dd3cbc72be0dbce7d1723177cf0329735d7d88014b1719c7221654cf2534b8845632ba15b09e516ce5010b1b4f6b5718b0c269f0db140d052c78410a182382de040cc4831c206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c080808137fb0b9bb952e24ebdf81f0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (13,2,'Yel Yan Sehpa','Yel Yan Sehpa • Mavi','HOME_AND_FURNITURE',890,20,21,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004284944415478daeddd314e145100c7e1ff6eb6a2d196c6c8052c3800851414341ec0682031c62370028e600c0904c201682c2cb4f000145e4043b1569b6863b28985858dd9a801767698f7def75516062633f37b6fe6edb0339acee601ca34b60b40c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c08080010183800101030206040c0206040c08185834b10bb8a97b97cfaeff9fbf6f9ed963ab339acee6f6021d16ab6701535bb74a163095a42be358c4a2827a7bfe5d0246bd1a16302060eab829751b2c60bab4f6f8b8cadf15abd0b460fdfecfdffff8f161bf8774bf7ef3349180e9bade3f7558f25fa75c0d0b981506bc4ccfd7b94816b080e92fe0ce093816b140c08080010103020601030206040c0818040c0818103008181030206040c0206020de4e58b0ad9ddd816fe1c7776f1da6f84a1d8a4b77f98c7da58e4b68f5da60042c060d236010b0e9d7c6236040c0808041c08080e3c1a6616c7cffcf54788a43c02060aa9b846fb7d97d4e89a65f016bb8fb0deea72bf5a6d93f66787a707457bffaeaf262e03be7c1e693ae7ed4fbd77babd8c2ed572743db69e7872f045c79ba54afb88cc7ea85724fb0b19d0be59e6616b12056a18d8b9884050c0818040c0818103020601030206040c020e0f8331128ef6433038319d8b888e957c01ac609165fa903be52270dbea6ccbbed1d44f7c0e0858c02765c41c0c417740bd899010206040c089858b0143020604332b1dc2860e7040206040c081862d543c020608331b1e8286040c08673040c081862ed43c080802d41c7ca858001011bc841c08080898568010302360013eb170206011bc2a11c13bb20de601aeffe3403ab97411e8ebad74104acdeb20f4ae337410256af4323e0f80c09040c08383e43a28d6b3133707c62e1d008d889c29d1d9496afa404ac6187239ec4aaf0b6c74983191810702c4163215ac02060703d256040c09e8246c08080dd32e1ba4cc080807155256040c08080e33324687c06b6041d0bd10206040caead040c666040c0b14a01020643bc80e33324ccc0608016302060a0ba802d41236088856801c70a0708180cd302060103f17ad134b932f1f9cba7764eac8d878fd42560bdd97b2b1911b67676ebb8556e28e0d337879a3422b8078602066b97d0858dc40bc7ecf9cb03e731ff3943fe75229575f73ea9f5da49cfdc6e1e5e38df06def3683a9bbbe78194b9ae3ec480a58b8c63110baae7121a5c422b19dd0a58cf28b6f280858da7b52b0c58e134f8d7140d052c78410a182382de040cc4831c206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c0808081a5fd02ba385ae479aa4a340000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (14,5,'Güneş Yan Sehpa','Güneş Yan Sehpa • Toprak','HOME_AND_FURNITURE',900,20,22,3,'SECOND_HAND',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004224944415478daeddda16e144100c7e1ff5d2e0d218127a8abaca516419af431488ba8a80581a9a841508ba8a04d1f83845460c1224ee0fa001748084710080cb914d2f6f6b63b33dfa75074b3bbbf99ddb9bddbd17c360d50a6b15d000206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c0818040c0818103020601030206040c0c0a2895dc04dfdfa787883336cebc81e5b9dd17c36b517e8b0583d0b98daba55b280a9245d19c7221615d4dbf3df1230ead5b080010153c74da9db6001d3a5fb4f4eabfc5bb10a4d0bd61eacfff9c7f78bbd1ed2fdf9edd23e17301dd7fbb70e4bbe72cad5b0805961c0cbf47c9d8b64010b98fe02ee9c8063110b040c0818103020601030206040c0808041c08080010183800101030206040c0206e2ed8405dbdc3e18f8167e7effc6618a9fd4a1b87497cfd84feab88456af0d46c062d0300206019b7e6d3c0206040c0818040c08381e6c1ac6c6f7ff4c85a738040c02a6ba49f8769bdde79468fa15b086bbdfe07eba526f9afd32c3d9d1b3bbfad3c71fee0d7ce73c7ffca3abff6afff5bb556ce1c98b9da1edb4ddc3b702ae3c5daa575cc663f542b927d8d8ce85724f338b5810abd0c6454cc20206040c0206040c0818103008181030206010707c4d04ca3bd9ccc06006362e62fa15b0867182c54fea809fd44983af29f36e7b07d13d307821a3801d571030f103dd02766680800101030226162c050c08d8904c2c370ad8398180010103028658f5103008d8604c2c3a0a1810b0e11c0103028658fb103020604bd0b172216040c006721030206062215ac080800dc0c4fa858041c0867028c7c42e883798c6bb3fcdc0ea659087a3ee751001abb7ec83d2f84d9080d5ebd008383e43020103028ecf9068e35acc0c1c9f5838340276a2706707a5e52b29016bd8e18827b12abced71d2600606041c4bd05888163008185c4f091810b0a7a011302060b74cb82e133020605c550918103020e0f80c091a9f812d41c742b4800101836b2b018319181070ac528080c1102fe0f80c09333018a0050c0818a82e604bd0081862215ac0b1c2010206c3b48041c040bc5e344dae4c7cfaf2b59d13ebd1c6437509586ff6de4a4684cded833a6e951b0af8fce495268d08ee81a180c1da25746123f1c2317bbaffd279cc7fce907f9d4865ddbd4f6abd76d233b79b8717ceb781f73c9acfa6ee792065aeab0f3160e922e358c482eab9840697d04a46b702d6338aad3c6061e369ed0a0356380d7e9ba2a180052f48016344d09b8081789003040c0818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c0818103008181030b0b4dfa8c261fe5e27f1b30000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (15,2,'İnci Yan Sehpa','İnci Yan Sehpa • Erik','HOME_AND_FURNITURE',910,20,23,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004254944415478daedddb16b135100c7f15f62a682ab83a343275df227b877ea240842877614dc8a43e9206e82a30e82203839b9f74fe862a70e1d1b704b0a4e165c1c24a8b4cde57aefbdcf67167bdcddf7bdbb974b6eb498cd0394696c178080010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c0808001018380010103020601030206040c0818040c08181030b06c6217705d774e76affe8f2f1fbeb7c7d667b498cded053a2c56cf02a6b66e952c602a4957c6b1884505f5f6fcb7048c7a352c6040c0d47153ea3658c07469e3f1872aff56ac42d382bbf77e3fdef3e368a787742fbeffb4cf054cc7f5fea9c392ff3ae56a58c0ac31e0557abeca45b280054c7f01774ec0b188050206040c0818103008181030206040c0206040c0808041c0808001010302060103f176c2824db7b607be85c75fbf384cf1933a1497eeea19fb491d97d0eab5c108580c1a46c02060d3af8d47c08080010183800101c7834dc3d8f8fe9fa9f014878041c0543709df6cb3fb9c124dbf02d670f71bdc4f57ea4db35f6678f3fcd56dfde94f67c703df394f1f4cbbfaaf0e3e1fac630b0f9f1c0e6da7bd78fb52c095a74bf58acb78ac5e28f7041bdbb950ee6966110b6215dab8884958c0808041c08080010103020601030206040c028eaf894079279b1918ccc0c6454cbf02d6304eb0f8491df0933a69f03565de6def20ba07062f6414b0e30a02267ea05bc0ce0c1030206040c0c482a58001011b9289e546013b271030206040c010ab1e0206011b8c894547010302369c236040c0106b1f0206046c093a562e040c08d8400e0206044c2c440b1810b0019858bf103008d8100ee598d805f106d378f7a71958bd0cf270d4bd0e2260f5967d501abf0912b07a1d1a01c76748206040c0f119126d5c8b9981e3130b8746c04e146eeda0b47c2525600d3b1cf1245685b73d4e1accc0808063091a0bd102060183eb29010302f61434020604ec9609d7650206048cab2a01030206041c9f2141e333b025e8588816302060706d2560300303028e550a103018e2051c9f2161060603b480010103d5056c091a01432c440b38563840c060981630081888d78ba6c995896fe7a7ed9c588fee6faa4bc07ab3f7d632224cb7b6ebb8556e28e08fef5e6bd288e01e180a18ac5d421736122f1db3677bfbce63fe7386fceb442aebee7d52ebb5939eb9d93cbc74be0dbce7d1623677cf0329735d7d88014b1719c7221654cf2534b8845632ba15b09e516ce5010b1b4f6b5718b0c269f0db140d052c78410a182382de040cc4831c206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c080808195fd025fdf60a84971e8280000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (16,5,'Ada Çizgili Defter','Ada Çizgili Defter • Yeşil','STATIONERY_AND_OFFICE',90,20,24,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004174944415478daedddb14e14511886e16f0977a02d8905d7b035c18adacaca92c61613ab858a445b1b4b2b2b6a2ac8c672efc0c482ace54a0c77404103896e9cc9ba73ce99e7a98cc6e6b8afff30333f4c9677ab0075da7104206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c08080010103020601030206040c08182ab7eb08ba7a7576ea1036e862e63cfb9bf8f9c0d295b14b68f5e27805ece3e5901130081893c1510b18ba387cf9da210898ba1b96b180318a050c1a163020600c61040c0206621ba91ccf166ffff8fbf3a3bffe9583cbe7ce0d13b8dc7ad79b1ffd727408b8ca7a358c800101838047eb76faa9f7df751f0b01d7dab07a89c7488537dc7b4975f1f1c3680f737af2ce274ac0b51a73ba8f4f40c62ea1d5eb2810b08fac0311302060d3c6b1206010b023000103f11c38f681c104b60f8c80d5ab61040c08181070ec0323600dab97788cd4f43e3098c080091cdfaa22b6144c60c0048edd3a308141c0808001010371132bf68131816d14c62e2102b60f0c0206040c028e7de0c47d2c046c1f18e2315215fbc0b69130810113d8d4c20406040c0818040c08181030108f91621f1813d846a15d42046c1f18040c0206e226562ade43ea7d15ddf53e966d244c60fbc060020fb10f6c6a610203020601030206040c0206040c0818881739621f1813d846a15d42046c1f185c42d7c736122630600267807d60530b13d83e3098c043ec0383090c0818040c08181030081810302060205ee4887d60046ca3f0e92ea19f8d844b68fbc060029b5a98c08080d3fc2e61dcc742c0f681c1d7c0f68131810101030206040c0206040c081848e23970fc6ca478af5bc0b10f0c021ec13eb0a985af81ed03838041c08080631f18043ce43e704b8f88e2c959dc85b60f0c26b069e34010b08faca37009cd3f7f70c7fcce867405ec430c2ea141c0808001010349dcc48a7d604ce031ef033b3a046c1f18040c0206041cfbc020603f1f18e231927d604c6040c0808041c0808001010302060103f12247ec0383096c1f18046c1f1801030206041cfbc00858c3ea1dd8ef6fdf1d423c46da78c3568231812b763113b0f12b600da3de8d9a2cef564ea11397d35b4ef7faeaab531270673f7fdcacf9d337c7ef1dd1167cf97cfef08bbdfd174e2363be89b53e481afbe71b49f0ed4ce0edf769086f6dfcfe0f6d145e5fc0450d520d575a6f3361571070f997be326e23dd1a7b2e37605fb25294324b2e3160e922e3789103e22eb4390c2ea1958c6e3d46d2331e23799103bcc8a170f42960c1234801fb1f416f0206e23b72000206040c0206040c081810300818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206aa710f7a0d742b48e1be600000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (17,2,'Kuzey Çizgili Defter','Kuzey Çizgili Defter • Kiremit','STATIONERY_AND_OFFICE',100,20,25,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c0000040a4944415478daeddd214e63511886e1af840da010ac018322955858010643025b68d0a46b20a9c1b0032c92a030b5581250481c416020290d6d4aef39f73c8f9acc64cc99bef35feebd3f0cde5f9e02d469c3118080010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c081810302060a8dca62358d4fde8d421acd0703c71084b1bf8f9c0d295b14b68f5e27805ece3e5901130081893c1510b1816b17b74ee10044cdd0dcb58c018c502060d0b181030863002060103b18d548e8fe9c5ccdfdf3fdefeedaf3cdcbc3a374ce072eb9d6f4edb20e0a2ebd5300206040c026ef714762f97febbee6321e05a1b562ff118a9f086975e523d98dc367b9877a7873e5102ae55cbe97e3f0119bb8456afa340c03eb20e44c080804d1bc7828041c08e00040cc473e0d8070613d83e300256af861130206040c0f68111b086d54b3c46eaf73e3098c080091cdfaa22b6144c60c0048edd3a308141c0808001010371132bf68131816d14c62e2102b60f0c0206040c02b60f9cc47d2c046c1f18e2315215fbc0b69130810113d8d4c20406040c0818040c08181030108f91621f1813d846a15d42046c1f18040c0206e22656cd7b484b5f452f7a1fcb361226b07d603081bbd80736b5308101018380010103020601030206040cc48b1cb10f8c096ca3d02e2102b60f0c2ea1eb631b0913183081bbd80736b53081ed038309dcc53e3098c0808041c08080010183800101030206e2458ed80746c0360a7fb6ed6723e112da3e3098c0a616263020e0feef12c67d2c046c1f187c0d6c1f1813181030206040c0206040c0808081249e03c7cf468af7ba051cfbc020e006f6814d2d7c0d6c1f18040c0206046c1f1804dce93e709f1e11c593b3b80b6d1f184c60d3c68120601f5947e1129a3f7f705b7e6743ba02f6210697d0206040c0808081246e62c53e302670cbfbc08e0e01db07060183800101db070601fbf9c0108f91ec036302030206040c027604206040c0808041c040bcc811fbc06002db070601db0746c080800101db0746c01a566fe7cea61e8bc463a4d5376c251813b862c3f1c42118bf02d630ea7509dd69c32ea7a55b8ec1fbcb935398e9f1f96dce9f9e9c8d1cd11a5c5f8dbf7eb1b7b3e5349a9ec0f383a467ff7c8d04df9f09bcfe3e0de1b58ddfffd08fc2eb0bb8a841aae14aebed4dd815045cfea5af8cfb916e8d3d971bb02f59294a99259718b0749171bcc8017117da1c0697d04a46b71e23e9198f91bcc8015ee45038fa14b0e011a480fd8fa0370103f11d39000103020601030206040c0818040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0818040c0818103008181030206040c0206040c080800101838001010302060103d5f80445967b20b7256d3c0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (18,5,'Yel Çizgili Defter','Yel Çizgili Defter • Mavi','STATIONERY_AND_OFFICE',110,20,26,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c0000041b4944415478daedddb14e14511886e16f8d3db7803740610f0d0585b1dc8e602c08e112b882bd04422c8c663b1a12424161a33d853780b1a0a3a0a4a3a0810436ce64dd3967cef354466373dcd77f98991f2637b7f701eaf4c6118080010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c081810302060a8dc5b47d0d5eed11787b044f3d9be43e86de2e7034b57c62ea1d58be315b08f974346c020604c06472d60e8626be78343103075372c630163140b18342c6040c018c20818040cc4365239d6aef65efcfdf3e9ab7fe5e3e9a673c3042eb7dec5cea7bf1c1d02aeb25e0d236040c020e066ddbdffdefbefba8f85806b6d58bdc463a4c21beebda4fae3f873b387b97df8d5274ac0b56a39dda727206397d0ea751408d847d681081810b069e358103008d811808081780e1cfbc06002db0746c0ead5300206040c0838f68111b086d54b3c461af53e3098c080091cdfaa22b6144c60c0048edd3a308141c0808001010371132bf68131816d14c62e2102b60f0c0206040c028e7de0c47d2c046c1f18e2315215fbc0b69130810113d8d4c20406040c0818040c08181030108f91621f1813d846a15d42046c1f18040c0206e226562ade43ea7d15ddf53e966d244c60fbc060020fb10f6c6a610203020601030206040c0206040c0818881739621f1813d846a15d42046c1f185c42d7c736122630600267807d60530b13d83e3098c043ec0383090c0818040c08181030081810302060205ee4887d60046ca3f0f92ea19f8d844b68fbc060029b5a98c0808033fa5dc2b88f8580ed0383af81ed036302030206040c0818040c0818103090c473e0f8d948f15eb780631f1804dcc03eb0a985af81ed03838041c08080631f18043ce43ef0981e11c593b3b80b6d1f184c60d3c68120601f5947e1129a7ffee0b6fcce867405ec430c2ea141c0808001010349dcc48a7d604ce096f7811d1d02b60f0c02060103028e7d6010b09f0f0cf118c93e302630206040c0206040c080800101838081789123f681c104b60f0c02b60f8c80010103028e7d6004ac61f50eecefd5994388c7484b6fd84a302670c5e6b37d8760fc0a58c3a877992637b7f74ea11397d32b4ef7e7e58553127067d77f7e2ff8d34f07478e6805be9dcc1e7ff16e7dc369a4e59b588b836464ff7c8d043f9e09bcfa3e0de1958ddfff611c85d71770518354c395d63b9ab02b08b8fc4b5f198f23dd1a7b2e37605fb25294324b2e3160e922e3789103e22eb4390c2ea1958c6e3d46d2331e23799103bcc8a170f42960c1234801fb1f416f0206e23b72000206040c0206040c081810300818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206aaf100e52a767cf771797f0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (19,2,'Güneş Çizgili Defter','Güneş Çizgili Defter • Toprak','STATIONERY_AND_OFFICE',120,20,27,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004114944415478daedddb12e2c6118c7e1ff8a42e506944a2d7720111721220a855aa1d942a3a0552844c4458844a5a55528947ad149140a0d091bb3593bdf37f33cd5c93939cd77f677de31332f83b797c700759a7104206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c08080010103020601030206040c08182a37eb089a3a3fd8760813b4353c7308631bf8f9c0d295b14b68f5e27805ece3e5901130081893c1510b189a585add750802a6ee86652c608c62018386050c0818431801838081d8462ac7fbddf0c7dfdf585ff8edaf5c5e3d3b374ce072eb1d6d44db20e0a2ebd5300206040c02eeadd99583b1ffaefb5808b8d686d58bc748a5373cf692eaced1756f0ff3746fcd274ac0b5ea73ba5f4f40c62ea1d5eb2810b08fac0311302060d3c6b1206010b023000103f11c38f681c104b60f8c80d5ab61040c08181070ec0323600dab178f91babd0f0c26306002c7b7aa882d051318308163b70e4c601030206040c040dcc48a7d604c601b85b14b8880ed03838001018380631f38711f0b01db07068f91ead807b68d84090c98c0a6162630206040c0206040c0808081788c14fbc098c0360aed122260fbc0206010301037b16ade431afb2abae97d2cdb4898c0f681c1046e631fd8d4c20406040c0206040c0818040c08181030102f72c43e3026b08d42bb8408d83e30b884ae8f6d244c60c0046e631fd8d4c204b60f0c26701bfbc0600203020601030206040c0206040c0818881739621f1801db28fcdeb69f8d844b68fbc060029b5a98c08080bbbf4b18f7b110b07d60f035b07d604c6040c0808001018380010103020692780e1c3f1b29deeb1670ec0383807bb00f6c6ae16b60fbc0206010302060fbc020e056f781bbf488289e9cb90b6d1f184c60d3c68120601f5947e1129abf7f70fbfcce867405ec430c2ea141c0808001010349dcc48a7d604ce03eef033b3a046c1f18040c0206041cfbc020603f1f183c46b20f8c090c0818103008d811808001010302060103f12247ec0383096c1f18046c1f1801030206041cfbc00858c3ea6ddbf1ed9c43f01869f20d5b09c604aed8d6f0cc2118bf02d630ea9da4c1dbcba35368c4e5f494d37db839714a026eecfee975c49f6eeeec3ba229b8383dfcfcc5f2e2bcd3489f6f628d0e928efdf3f524f8ee4ce0e9f769084f6dfcfe876e145e5fc0450d520d575a6f67c2ae20e0f22f7d65dc8d746becb9dc807dc94a51ca2cb9c480a58b8ce3450e88bbd0e630b8845632baf51849cf788ce4450ef02287c2d1a780058f2005ec7f04bd091888efc8010818103008181030206040c0206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0818040c081810300818a8c60729427dcfea34e2d40000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (20,5,'İnci Çizgili Defter','İnci Çizgili Defter • Erik','STATIONERY_AND_OFFICE',130,20,28,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004174944415478daeddda14e1c511886e16f81abc0e050c5701f28140ab5209b6c8220088268102424484035698242711f6ba8aa20c180064f82c0d00436cc66d93967e67954d3a6e674dffec3ccfc30787e7c0a50a70547000206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c08080a1724b8ea0a9d39fbf1cc20c8dce0e1cc2d4067e3eb07465ec125abd385e01fb783964040c02c66470d4028626d637361d8280a9bb61190b18a358c0a061010302c61046c0206020b691cab1f877e7c3dfdf1b7efa574e2e579c1b2670b9f54eb637bc777408b8ca7a358c80010183807bebe5c7c5d47fd77d2c045c6bc3ea251e2315def0d44baa875787bd3dcca3ad239f2801d7aacfe9be3f0119bb8456afa340c03eb20e44c080804d1bc7828041c08e00040cc473e0d8070613d83e300256af861130206040c0b10f8c8035ac5ee23152a7f781c104064ce0f85615b1a56002032670ecd681090c0206040c0818889b58b10f8c096ca330760911b07d60103020601070ec0327ee632160fbc0108f91aad807b68d84090c98c0a6162630206040c0206040c0808081788c14fbc098c0360aed122260fbc0206010301037b152f11ed2d457d14def63d946c204b60f0c26701bfbc0a616263020601030206040c0206040c0808081789123f68131816d14da2544c0f681c125747d6c2361020326705ad80736b53081ed038309dcc63e3098c0808041c08080010183800101030206e2458ed80746c0360affdf25f4b39170096d1f184c60530b131810703abf4b18f7b110b07d60f035b07d604c6040c0808001018380010103020692780e1c3f1b29deeb1670ec0383807bb00f6c6ae16b60fbc02060103020e0d8070601b7b90fdca54744f1e42cee42db070613d8b4712008d847d651b884e6cb1fdc3ebfb3215d01fb10834b681030206040c0401237b1621f1813b8cffbc08e0e01db07060183800101c73e3008d8cf0786788c641f181318103020601030206040c0808041c040bcc811fbc06002db070601db0746c080800101c73e3002d6b07a5bf6e76eec10e231d2cc1bb6128c095cb1d1d98143307e05ac61d43b4b83e7c727a7d088cbe939a73bbeb9764a026eecf6e1df843fdddedd774473f0fbfcf8ed176bcbab4e237dbe893539483af6cfd793e0bb3381e7dfa7213cb7f1fb1dba51787d01173548355c69bd9d09bb8280cbbff4957137d2adb1e77203f6252b4529b3e41203962e328e173920ee429bc3e0125ac9e8d663243de331921739c08b1c0a479f02163c8214b0ff11f4266020be2307206040c0206040c0808001018380010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c02060a01aaf1c4575e880b83d4f0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (21,2,'Ada Kalem Seti','Ada Kalem Seti • Yeşil','STATIONERY_AND_OFFICE',60,20,29,3,'SECOND_HAND',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c0000040c4944415478daeddcb14b5b411cc0f1b308017191b8063a14fa1f64121193a5b353e8d23d19ba58704a5c7571d0dd459c9c5daa948ef90f0a1d8a196d1041043747c7bc7789ef72c9e7337bafedf1befe5e5e8eaedc3dde07204f1f6c010818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030226a5dd56c7260818103029c6af212c6040c024faf46b080b1810302060ca7e7be4295ac08080497478c31016305085555b90d7ccbcbdb99cd5d5ae0fb6b2fb3b63021342082f3fcf6c828071e03138a42960cc6704ecc0e33cf5e990a68031841130ca14300e3c068734058c598d801d78ec64f1faca101630101ca574e0316662d7da5d87344d60d27f0aade6f9d92767013bf0887d16b0f93c8bc198e35380805996038f393e3f3ba419bcc45a98215cf02553addd8dbbd767fea228eec51826f0528fb2e849557ca1c763013bf0887d16b059edef2c6016fbc063eeafaf0c610143f0169a2c0f3ce6f2fe7c7ef6d904f629d4f3b34fce020604ecc063dac1e8c945c0be11b1cfc14b2ce6e8c0637dd88bf823c6cdd354ffba5abbdb585f8b58387a7af632cf045ea8b11057ef340ba717576fa985c6af8041c0f808679f05ec5ec13e0b18048c49629f05ec2ec13e0b1810f0721c1eb4cff659c0101ca55c2eb57677ef7010b1f0aa3fb07bf6d9044e2ceeae9a66a17db6cf020601030206040c0206040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c08080010183800101030206deacdc3ddedb85087b8783885557fdc9abeac3decef566a9cbfefaf27fdc3c9df863bbadcec6f6e752577ef8fde7f6e672e28f35d6d79afb3f4a5d79787c347a7a4eb8cf2630efa26cbdc59794adb7f892b2f5c62d41c029c76f9185ae5ccd95050c0818103008181030206060a2555b50b1d1df7fae8c80332e0d9b1c1ca54c7baf7cbf388f5875f2f59b2b5773e5c6a78f02f6bb7c96f75691fbd5952bbbf262149e5fc01eba785779859d41c08a45cff905ac5b949c65c0d245c6c1410e08de429bc3e0115ac9e8d6d7487ac6d7480e7280831c0a479f02163c8214b0df087a133010fc8f1c8080010183800101030206040c0206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c0808001018380816cbc02755d80933949b88b0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (22,5,'Kuzey Kalem Seti','Kuzey Kalem Seti • Kiremit','STATIONERY_AND_OFFICE',70,20,3,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004084944415478daeddca14f1b511cc0f107a9a89d2084d07fe1ccd4425158fa172c954da89845346882989d80a492f0174070b811d4cc59e4082c0824150b999cecdd6b7bafaffd7c74efc25eeedbdfddf5651bef2f8f01c8d3a6250001030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0a454f4861641c0808049317e0d6101030226d1d3af212c6040c08080a9fbeb91bb6801030226d1e60d4358c040135a9620af99595e9fcfeb6cb7a3fdecfe664c604208e1f7cf4b8b20606c780c36690a18f31901dbf0b84c7ddaa429600c61048c32058c0d8fc1264d01635623601b1e8759bcbe3284050c045b296d788c99d89d6edf264d1398f44fa1cddc3f7b7216b00d8f5867019bcff3188c39de05089875d9f098e3fdb34d9ac14bac9519c2155f3275bafdb86b7dee2f8ae25e8c6102aff5288b9e54d50f747b2c601b1eb1ce0236abfdcd0266b5373ce6fefaca101630046fa1c972c3632eefcf97679d4d604fa1ee9f3d390b1810b00d8f6907a33b1701fb45c43a072fb158a20d8f1fe549cc3771719aea5fd7e9f6db5b3b11074e5e9fbdcc3381576a2cc4d53bcb81b38babb7d681c6af8041c07884b3ce0276ad609d050c02c624b1ce027695609d050c08783d360f5a67eb2c6008b652ae974eb77f3f1a441cb87736b67ad6d9044e2ceeaa9ae540eb6c9d050c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c08080010103020601030206040cfcb7f1fef2681522dc8f061147ed9d8da77ee6a33c79b8fa53ebb45fbe6e6f16a7533f56f48617c5df5a673e2a5be5f5f9d48fb5b776ee0687b5ce7c30be99bc3e275c67139885a85b6ff543ead65bfd90baf5c61d8280538edf2a073a7333671630206040c0206040c0808081a95a96a061bf9ede9c1901675c1a1639d84a99f65a99fc388e38aafdedbb333773e6cfbb9f04ecbb7c9ed75695ebd5991b3bf36a149e5fc06eba58a8bcc2ce2060c5a2e7fc02d62d4ace3260e922e3602307046fa1cd61700bad6474eb67243de367241b39c0460e85a34f010b1e410ad83782de040c04ff2307206040c0206040c0808001018380010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c02060201bff00d0a28d9a011e2f2d0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (23,2,'Yel Kalem Seti','Yel Kalem Seti • Mavi','STATIONERY_AND_OFFICE',80,20,31,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004124944415478daeddcb14b1b511cc0f167c99641d72ca5fe030e59ba5409386408051737113a48e99f70839343fe04110741b2752914290e05d1c92583ff80d2412741870e8283a363ee5e927b79c9e733e7aef6715f7f7797874bf78f2f01c8d3074b000206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c080804969a3dbb3080206044c8af16b080b181030899e7e0d6101030206044cd56f8fdc450b18103089366f18c20206ead0b00479cdcccbf3b3499ded4ff125bb9f1913981042f87fd1b70802c686c76093a680319f11b00d8fb3d4a74d9a02c61046c02853c0d8f0186cd21430663502b6e1b197c5eb2b4358c040b095d286c79889ddec1436699ac0a47f0aade7fed993b3806d78c43a0bd87c9ec460ccf12e40c02cca86c71cef9f6dd20c5e62cdcd102ef992a9d929e2aef589bf288a7b318609bcd0a32c7a52953fd0edb1806d78c43a0bd8acf6330b98f9def098fbeb2b4358c010bc8526cb0d8fb9bc3f9f9d7536813d85ba7ff6e42c6040c0363ca61d8cee5c04ec1b11eb1cbcc46286363c2e0f7723fe89e7f669aaff5db353b4565e230e7c786a78996702cfd55888ab779c03c717576fa5038d5f018380f108679d05ec5ac13a0b18048c49629d05ec2ac13a0b1810f0626c1eb4ced659c0106ca55c2ccd4eb1531c471c38e8ef593deb6c02271677558d73a075b6ce020601030206040c0206040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c08080010183800101030206de2ddd3fbe5885083bc571c45183fedec8cf2c0f77bffe5caf74dadfdb57cfedd3911fdbe8f63eb6b72a9df9dff0d7e5f9d9c88fb5565e377f9c543af3dfc36f0f4f8d84eb6c02331555eb2d7f48d57acb1f52b5deb8431070caf15be64067aee7cc0206040c0818040c081810303052c312d4ecf6eec6991170c6a5619183ad9469af95fda3eb88a30ebe7f76e67acebcfa694dc07e974ff2da2a73bd3a736d679e8fc2f30bd84d17539557d81904ac58f49c5fc0ba45c959062c5d641c6ce480e02db4390c6ea1958c6e7d8da4677c8d642307d8c8a170f42960c1234801fb8da0370103c15fe400040c0818040c0818103020601030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c64e30d646980c57c779aee0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (24,5,'Güneş Kalem Seti','Güneş Kalem Seti • Toprak','STATIONERY_AND_OFFICE',90,20,32,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c0000040f4944415478daeddca14f1b511cc0f107690806fe01480d92e0a82398922cfb139a05411088aa2543cc54d44282422008822cfb13c892cecc82230804868027c30c523189ecdd6b7bafaffd7c74efc21ef7e577777dd9dcdbcb7d00f2346f0940c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103029adefb42d828001019362fc1ac20206044ca2a75f4358c08080010153f6db2377d10206044ca2cd1b86b080812ad42c415e33f3ae773aaab35d7ddfcaee67c6042684101e7fffb40802c686c76093a680319f11b00d8f93d4a74d9a02c61046c02853c0d8f0186cd21430663502b6e1b19dc5eb2b4358c040b095d286c798895d6fb66cd2348149ff145acdfdb3276701dbf0887516b0f93c8ac198e35d808099950d8f39de3fdba419bcc49a9a215cf02553bdd98abbd647fea228eec51826f04c8fb2e84955fc40b7c702b6e111eb2c60b3dacf2c60a67bc363eeafaf0c610143f0169a2c373ce6f2fe7c72d6d904f614eafed993b3800101dbf0987630ba7311b06f44ac73f0128b09daf0d8bfeec4fc221bdd54ffba7ab3b5b0b41a71e0fbeb93977926f0548d85b87a8739707871f5963ad0f8153008188f70d659c0ae15acb38041c09824d659c0ae12acb3800101cfc6e641eb6c9d050cc156cad9526fb62ebafb1107ee75cead9e753681138bbbaa8639d03a5b67018380010103020601030206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c080800101031fe6de5eeead42848bee7ec4517b9df3819fe95f772eaf9e4b9d76f7f34aadd11df8b1f59df6b7ed7fa5ce7cfc67f1ae773af0630b4bab67879f4a9df9e0e8d7fbeb53c2753681198bb2f5163fa46cbdc50f295b6fdc210838e5f82d72a03357736601030206040c0206040c081818a866092a76f3f0d7991170c6a5619183ad9469af95db1f5f238edaf872e2ccd59c79736d59c0fe968ff2da2a72bd3a7365679e8ec2f30bd84d17639557d81904ac58f49c5fc0ba45c959062c5d641c6ce480e02db4390c6ea1958c6e7d8da4677c8d642307d8c8a170f42960c1234801fb8ba0370103c1ffc8010818103008181030206040c0206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0818040c081810300818c8c67ff85f892f64ade0380000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (25,2,'İnci Kalem Seti','İnci Kalem Seti • Erik','STATIONERY_AND_OFFICE',100,20,33,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004094944415478daeddc214824511cc0e1a76eb5ba60110c97b46c5cac46d36210ac5a6505113188c1208262d52a18c46430d88d5bce6410ae9c6853ab82d1b8336fd779fb76bf2fefcc798ff9f99f997d38f6fefc16803c8d5b021030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206044c4a8da5964510302060528c5f4358c0808049f4f46b080b1810302060ca7e7be42e5ac0808049b479c310163050859a25c86b66766eaefb75b6db9d85ec7e664c604208e1e5fec42208181b1e834d9a02c67c46c0363c0e529f36690a18431801a34c0163c363b04953c098d508d886c75616afaf0c610103c1564a1b1e632676bdd9b649d30426fd536835f7cf9e9c056cc323d659c0e6733f06638e7701026654363ce678ff6c9366f0126b688670c1974cf5663bee5aeffb8ba2b8176398c0233dcaa22755f103dd1e0bd88647acb380cd6a3fb38019ee0d8fb9bfbe3284050cc15b68b2dcf098cbfbf3c1596713d853a8fb674fce0206046cc363dac1e8ce45c0be11b1cec14b2c0668c3e3c4c37ac43ff1357796ea7f576fb627a7622ea48fd74f2ff34ce0a11a0b71f5f67260efe2ea2d75a0f12b6010301ee1acb3805d2b58670183803149acb3805d2558670103021e8dcd83d6d93a0b1882ad94a3a5de6c1f6f1c441cb879ba6bf5acb3099c58dc55d5cb81d6d93a0b18040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c0818f831f6fefc6615221c6f1c441cb579badbf533130feb47e733a54ebbb5f6ef6beeacebc71a4badd5d946a9335f3c753a37d75d3f363955db5fd92f75e6bdcbbd8fd7cf84eb6c02f32bcad65bfc90b2f5163fa46cbd718720e094e3b7c881ce5ccd99050c08181030081810302060a0ab9a25a8d8dfff8fce8c80332e0d8b1c6ca54c7baddc1d5e451cb5b8bdecccd59c797efa8f80fd2eefe7b555e47a75e6cace3c1c85e717b09b2e7e555e616710b062d1737e01eb16256719b0749171b0910382b7d0e630b8855632baf535929ef135928d1c602387c2d1a780058f2005ec3782de040c047f9103103020601030206040c0808041c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030908d6f446380bf8b1efb130000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (26,5,'Ada Masa Takvimi','Ada Masa Takvimi • Yeşil','STATIONERY_AND_OFFICE',125,20,34,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000003fa4944415478daeddd314e54511886e10f42456c5c008985093bb0b4189640456562c30a30a1022b135d818d0915154b600a4b77606261a0a43024869ac2c41007873b1307ff7bcef354328c2771ee793966b8fcac5d5c5f0518a7752f010818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c08181030081810302060103030561b5e82074d76f67eff797a7e6a91f61671027751efec871669601101f752ef72bbc42295171130206040c0206040c0808001018380814ad62eaeaf3af9a7eebe3d5ef4affcf8fcf5dec79fbedcb648fd45ce8e8ee35ee83ed3a599ebde76c6ebeac50610b08b876d206040c08e5f3ad90c4e601030206040c0206040c08080ff8f7b6fcd5de87e5d8b145f44c07d35bcdcfeb048e545e2a791e27bf794d7e44f35388141c08080010183800101030206040c0206040c0818040c0818103020601030206040c00bf9f2e1bd0b4cdb9bc1090c02f67517db40c02e1e36404ca5fc65ebc9e6dd0f5f1cbcb19b7b4ef7f2e78d80471c309d6b32606f628180010103020601030206040c0818dab2e125c8b0bbb506de9167853a2b3881d59b85eec4b4429d1504ac5e6d8c750501030206040c0818040c081810701e7372d2fce758a1ce0a02d6b036c6bd4227ccc42266623981010103020601030206040c081862a44e8cd4b1428cd471021ba9638518a923602375ac206040c0808001018380010103028e913a56702f8780b511237562a44e8cd42146ea3881010183800101030206040c020662a44e4937d3d77ffbd4e6e4538cb33152c7093cc67a1ffcac7119315247c065eb1df21c75c5481d0103020601030206040c081804dc9e21f769cc7f8e7119315247c0651b1e52b8ba62a44e8cd489913ac4481d2730f82f34206040c0808041c080808118a9f30f18461323759cc0edd51bc32e62a48e80475baf3662a48e80010103020601030206040c02ee936117315247c00d37ac8d18a913237562a40e3152c7090c0818040c0818103008181030206040c0206040c0408c95bd63b2b3e78a32d0f4fcd409ac5e6c1801bb18d836dd06ac5ebadd3cdec40201030206040c3113aba8cb6fdf671f7cb57fe85ab284938feffe7864ebf93301afbc580db38a7a6715efb96ec003bbd530ababb77ec915035e225d781cd532f62616c49b58ce619cbd025632baedf0db48d049b1cdfe6e2461d370a83dfe723385eb33dec4ea96e00529603afd8aa037010371230708181030206040c0206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0818040c08181030081810302060609e5b1d6a937851d9fc680000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (27,2,'Kuzey Masa Takvimi','Kuzey Masa Takvimi • Kiremit','STATIONERY_AND_OFFICE',135,20,35,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000003f94944415478daeddd314e545114c7e13f84c2d8595810d7308da525adecc1c490c81658015b808498b8076c29296d68698d24147460616161628c131f6f260eefbe7bbeaf92819c62e6fdb866781cb61e6eae03ccd3b6a700040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c08181030081898ab1d4fc1a316fb87bfff7d757e62487f439cc025ea5dfed0900e8608b84abdeb5d2586b43c44c08080010183800101030206040c0206e256ca295c1e1dfcafe767c551864c33e4cdf19980cba64b27af7bdf196fab17178080bd78b80c040c08d8f14b918bc1090c0206040c0818040c081810f0344e173f463e68c84c8708b856c3eb5d1f86b43c64d6b61e6eaee367f714d0e56f35388141c08080010183800101030206040c0206040c0818040c0818103020601030206040c02bd93bfbec05a6ef8bc1090c02f67d17978180bd78b800622be52fcf5eeefef9e1c5c15b5773e574bfdf7e13f08c03a6b82e03f626160818103020601030206040c08080a12f3b9e828cbb5b6be41d7926b433c109acdeac7427a609ed4c10b07ab531d7090206040c081810300818103020e03ce5e6a4e1af31a19d0902d6b036e63da1083bb1889d584e6040c0808041c08080010103028658a9132b754c88953a4e602b754c88953a02b652c70401030206040c0818040c08181070acd431c1bd1c02d646acd489953ab1528758a9e30406040c0206040c08181030081888953ae973a5cefdc5fb7f7deaf9de470b7162a58e13b8d9953a03f53efa590b3762a58e80275ca933a6cfe1afd167acd4113008181030206040c0206040c0e96ea5ce98fb3486bfc6c28d58a923e00957ea0cf739a6707dc64a9d58a993c44a1d62a50e206040c0808041c08080010143acd4895febb78c2656ea38818baed4312156ea0878a62b754c88953a0206040c0206040c08181030083856ea98102b7504dcd74a1d1362a54eacd489953ac44a1d2730f82f34206040c0808041c080800101838001010302065266adec62ffd02bca4857e7274e60f5e28211b01703974dd980d54bd98bc79b58206040c0808021766235eacbd7bbe507df7d38f25ab2864fa7c77f3df2fad50b016fbc580db3897a9735de73bb018fec56c36caedef64b6e31e035d285a7d15ac6dec4827813cb398cb357c04a46b7057f8c04458aedf66f23099b8e43adf8c7cd14aecf7813ab2cc10b52c014fd8ea037010371230708181030206040c0206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0818040c0818103008181030206060c84fd72fac29d9abea6e0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (28,5,'Yel Masa Takvimi','Yel Masa Takvimi • Mavi','STATIONERY_AND_OFFICE',145,20,36,3,'SECOND_HAND',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000003f24944415478daeddd3d4a5c611886e147992a55da34a21bb0c8022c92c2c2c6050841414296e00a5c82844024902d585868e112dc80a9b412520584142902419c783c0e8cf3fd5c571547790bcfb9fd603c795dbabebd0b50a765df021030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c02060a05613df82276d6c6efdfbf7c5e98921ed0d71027751eff48786343044c0bdd43bdb5d6248c943040c0818103008181030206040c02060201ea55c849d832f458d3264de43be1fee0b58bad47ddddbce7859bdb80104ece2e13610302060c72f9ddc0c4e601030206040c0206040c080801763e5edf6c8170da9748880fb6a78b6fbc3909287546de9faf62e7e774f079afc5f0d4e601030206040c0206040c0808001018380010103020601030206040c0818040c081810f0b39c1dedbac0b47d33388141c07eeee23610b08b871b20b652fef5e6f5effb1fbeff74ec6eee39dd9b9f1301571c309d6b32606f628180010103020601030206040c0818da32f12dc8b8a7b5463e91674239139cc0eacdb39ec434a19c090256af366a9d206040c080800101838001010302ce4b6e4e1afe1a13ca9920600d6ba3ee099db0138bd889e50406040c0818040c08181030206088953ab152c78458a9e304b652c78458a923602b754c1030206040c0808041c080800101c74a1d133ccb21606dc44a9d58a9132b7588953a4e6040c0206040c08080010183808158a9132b75feefd7f9de639f7af5eeab953a1ee4700297bb6862a0de273f6b658780d5bbc8fb724c9fc35f63a58e800101030206040c0206040c0838edadd419f39cc6f0d758d921600d2ff2be1cee734ce156eac44a9d58a943acd47102030206040c0206040c0818040cc44a9d58a96342acd47102f7bb52c78458a923e04a57ea98102b75040c0206040c0818103008181070acd4312156ea08b8ad953a26c44a9d58a993c44a1d62a50e206040c0808041c08080010183800101030206040cb156b60a1b9b5bae28235d9c9e3881d58b1b46c02e066e9b6e03562fddde3cdec40201030206040cb113ab50573f2ea75ffcf0f1c0b56406df3e1f3e78656d755dc0732f56c3cca3de6985f75c6ec023bbd530f3abb7fc924b0c788674e1659496b137b120dec4720ee3ec15b092d16d87bf46824e8a6df66f23099b8643edf18f9b295c9ff12656b7042f4801d3e94f04bd091888073940c08080010103020601030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c0808001010343fe008aea89695bc67c160000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (29,2,'Güneş Masa Takvimi','Güneş Masa Takvimi • Toprak','STATIONERY_AND_OFFICE',155,20,37,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000003f04944415478daedddbf6a146114c6e137218808f10aec2cd35a5b48c0cb10b54891560b1b0b1b0beb142954721942f00a6c53a4b0f3028282182b0b41c4c5d9d9259bf9e63bcf53993f9e2233bf7cb0999c6c5d5e9c0798a76d5f021030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0206060ae767c0996dadb3ffcf3efb3d32343fa1be2042e51efe29b86743044c055ea5def2e31a4e5210206040c0818040c0818103020601030108f524ee1fdaba7abffa79b5731ca9069863c7ef956c065d3a593ebde77c6dbeac50d2060170fb7818001013b7e297233388141c0808001018380010103029ec6b3fb3f46bed390990e1170ad86d7bb3f0c6979c8ac6d5d5e9cc7cfee29a0cbdf6a70028380010103020601030206040c0818040c0818103008181030206040c0206040c080805772f0e6830b4cdf3783131804ecfb2e6e0301bb78b801622be56f3776effcfde6f1f387eee6cae9fefcf645c0330e98e2ba0cd88b58206040c0808041c080800101030286beecf81264dcd35a239fc833a19d094e60f566a527314d68678280d5ab8db94e1030206040c0808041c080800101e73a37270d7f8e09ed4c10b086b531ef0945d88945ecc47202030206040c0206040c08181030c44a9d58a96342acd471025ba96342acd411b0953a2608181030206040c0206040c0808063a58e099ee510b03662a54eacd489953ac44a1d273020601030206040c0808041c040acd489953a9b9af0fde393ff7de8d6837756ea3881add46977c240bd4b3f6aa58e80add49972c2983e873fc74a1d01030206040c0206040c08181070fa5b5531e6398de1cfb15247c056ea4c3961b8cf31855ba9132b7562a50eb152c7090c0818040c0818103020601030102b7562a58e09b152c7095c77a58e090256af3662a58e80010103020601030206040c0226e965958c0902d6b036acd489953ab1528758a9e30406040c0206040c0818040c0818103020601030206020d6ca2eb7b77fe88a32d2d9e9911358bdb86104ec62e0b6291bb07a297bf378110b040c08181030c44eac467dfafc75f19d8f0e5eb896ace1e4f8f53fefb977f7b680375eac86d944bd8b1aefb9dd804776ab6136576ffb25b718f01ae9c2f5682d632f6241bc88e51cc6d92b6025a3db823f468222c576fbb791844dc7a156fce3660ad767bc885596e00529608a7e47d09b8081789003040c0818103020601030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103030e417fa41a8217e276f1a0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (30,5,'İnci Masa Takvimi','İnci Masa Takvimi • Erik','STATIONERY_AND_OFFICE',165,20,38,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000003e94944415478daeddd2f4b5d711cc7f18f621a58178c0b6b2bf721ac9b4c83c1606571601b06310c9b605c1196966eb2fb102c6b7b0013d6545832188431bc783c5e38dedf9fd72bcd3f7c83e7bcfd8debf1ebdad5c565803aadfb128080010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c080800101838001010302060103b5daf02578d46c7be7dfbfcf4fe786b437c409dc45bd8b6f1ad2c01001f752ef72778921250f1130206040c0206040c080800101838081789472158e3e7f2d6a9421530fd93dde13b074a9fbbab79df1ba7a710308d8c5c36d206040c08e5f3ab9199cc0206040c0808041c080800101afc6fb57b391ef34a4d22102eeabe1e5ee0f434a1e52b5b5ab8bcbf8d93d1d68f2b71a9cc0206040c0808041c08080010103020601030206040c0206040c081810300818103020e027d9ffb1ef02d3f6cde0040601fbbe8bdb40c02e1e6e80d84a7967f3e5c6ff6f1ebc3b7037f79ceef59f1b01571c309d6b32602f628180010103020601030206040c0818dae251878c7c5a6be41379269433c109acde3ce9494c13ca992060f56aa3d6090206040c081810300818103020e03ce7e6a4e1cf31a19c0902d6b036ea9ed0093bb1889d584e6040c0808041c08080010103028658a9132b754c88953a4e602b754c88953a02b652c70401030206040c0818040c08181070acd431c1b31c02d646acd489953ab1528758a9e30406040c0206040c08181030081888953ab152a7dc097fcf3e3ef4a1176f4facd471025ba953ee84817a1ffda8953a02b652679513c6f439fc3956ea0818103008181030206040c020e058a9d3de8431cf690c7f8e953a02b65267951386fb1c53b8953ab1522756ea102b759cc0e0bfd0808001010302060103020662a54eacd431c109acde58d951f70401ab571bb54e1030206040c0808041c080800101c74a1d13048c365a9b102b7562a50eb152c7090c081810300818103020601030206040c0808041c040ac959dda6c7bc71565a4f3d3b91358bdb86104ec62e0b6e93660f5d2edcde3452c1030206040c0103bb10af5f3f7afc5777ef8f4c5b56409dfbf1dde7bcf9badd7029ebc580d3345bd8b0aefb9dc804776ab61a6abb7fc924b0c788974e1799496b117b1205ec4720ee3ec15b092d16d873f46824e8a6df66f23099b8643edf18f9b295c9ff12256b7042f4801d3e97704bd091888073940c08080010103020601030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c08080010103436e0183e58be1cb6f8bff0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (31,2,'Ada Laptop','Ada Laptop • Yeşil','ELECTRONICS',12400,20,39,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004f14944415478daedddc16a135b1cc7f193901728b8155c287d03dd154956ae5c4a9e4070af0fa1fb429fa07421b873d5225dfa0605171297114adec08522626a499a7126bf733e9fdde5da8b33f3ffe6cc4c3373478bd5b20099c676010818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c081810300818103020601030906a52d3c64c677347944d5c9c9fd6b121a3c56a295d64ec145abd981c01ab17f3e326161477a17d7c62111630206040c0507c9123cbc1d1a183dd9aebcb2b014b97ec435f77c663f5620604ecc86112040c08d8f24b23f360050601030206040c0206040c08181030081810302060281ee8872d7d7af6fd5fffeae9c77bf68f8009eb76fdcf2859c024a57be38fc8d8353079f576f2b35881192c5d4bb11598f87a2dc50226be5e0d0b98ec7a352c6040c00cba485a84054c765d1a16300818065a182dc20206010302c6f9b3b3680103020601030206040c0818040c081810309de8ff9d55de92256010302060d67d7ef7d659b4f3670107d79bd53002e6efb537a8e17e1646cbaf80c3ce9c35ac5e01675ff73a9746c0d977ad521afe7f8ba4e557c0d9f79c5b6e58bd02f6bba5d486d52be07ab20c6a78f7f03af98f20e0fd5a541bb92f2d5d01577b4a9cd5f0b629de79e175bb7e4313bb60f00bda9f3ffef8f59baca5f89637c2eeb8e4fefefa5aca3e11b0db5179f3dac389b1869d4227dd4c76deb8be13ec130127fd2aa8f179bd71f3352ce0a45fe4363bafb76cb886059cd49879b54f049c3d49adcdab3e055cdb9cb533d31b6ea9c805ecf3c2f74f052c270dfb5013b0b931b277db340d0b386c62aa1cd95d364ac3020e9b15236b8708387b4a6a1ad94eb645c3020e9b8f3a46b6c3ad68bc6101e74d46fac876fef76fb9610147ce8453473b44c0d9d3103ab21e0211b0305247d643200296848f1b0d0bd8492902667f1a76d7adcd4f3401d773d4fddeabc186055cd5f1f6cd93d61a16706d47da257153bb62ec18dba8e2292e011b749be6292e013bae36d0ae10b0e1f61691e22eb4b1b6b1f6b0800d74539bac5e019b2d1b8e800db16709048c86d52b60cbafe7e911b0d9b237682a60f3eab5720236a9f68c9d2c60f5da3f08d874eecf5eb29f058cffc31802a6df576aa957c0b8e840c0f4deb0da054c6ac3ea1530a90dab57c0b81e46c0f4deb0b0054c6ac3ea1530a90dab57c0b81e46c068787bd797570206040c081898d4ba618f9e3cfff31f0f8e0e1decd6d47adddb44c00d1e4b9c42030206040c0818040c081810f02f17e7a70e212d4f911518acc03e3e313f02d63026672ba3c56a99fbb73f393e3385eceee5ab1702962e32760aad5ecc55ad2bb074b11447062c5d649c7a0aad5e4c5de40a2c5d2cc591014b171947062c5d649c7a0dac5e5cd345aec0d2c5521c19b07491716ac0d3d9dc1c503c1111770d7c727ca65ed24d67f3014f21870cf8ecfd07879f0a0c38c9dec801c503fd4063017b9306c57dace81558c3a8b754f95de86f5fbe1a0ef6c7fd870f8aef422b19dd36fd4e2c3dd372b155bd9552d834126afd012b9cfafa14b0e00529607c22e84dc040f1554a40c0206040c0808041c08080010103020601030206040c02b60b40c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c74e8075a944e2453d028730000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (32,5,'Kuzey Laptop','Kuzey Laptop • Kiremit','ELECTRONICS',12410,20,40,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004ef4944415478daedddb18a136b18c7e1c9921bb0b2b0b64c63a3b59560c0de4e10361761b917b10bc2768285b0c50a5b595bd9a44d2bc4ca32cd16168a885997643366f2ffdee7e90ec73d3833ef2fdfcc6c66ce68b55c7440a623bb00040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c08181030081848356e696326d39923ca26e697a76d6cc868b55c4817193b85562f2647c0eac5fcb889059dbbd03e3eb1080b1810302060e87c9123cbd9e4dac1aee6783e16b074c93ef46d677ca45ecc80801d394c828001015b7e29320f56601030206040c0206040c08080010183800101030286ce03fdb0a5272fefffeb5f7d7ef7cdfe113061ddaeff19250b98a4746ffc1119bb0626afde5e7e162b3083a56b29b602135fafa558c0c4d7ab6101935daf86050c08984117498bb080c9ae4bc3020601c3400ba34558c0206040c0387f76162d6040c0206040c080800101838001010302a617fb7f6795b7640918040c0898754fdf7e7416edfc59c0c1f566358c80f97bed0d6a783f0ba3e557c06167ce1a56af80b3af7b9d4b23e0ecbb56290dffbf45d2f22be0ec7bce951b56af80fd6e29b561f50ab89d2c831ade3dbc5efe2308f8b016d522f7a5a52be0664f89b31ade36c53b2fbc6ed76f686c170c7e41fbf3c73fbd7e9eb514dff246d81d97dcdf5f5f4bd92702763b2a6f5ef77062ac61a7d04937939d37aeef04fb44c049bf0a2a3eaf376ebe86059cf48bdcb2f37acb866b58c0498d9957fb44c0d993546d5ef529e0d6e6acce4c6fb8a52217b0cf0bdf3f15b09c34ec434dc0e6c6c8de6dd3342ce0b08969726477d9280d0b386c568cac1d22e0ec296969647bd9160d0b386c3eda18d91eb7a278c302ce9b8cf491edfdef5fb9610147ce8453473b44c0d9d3103ab21e0211b0305247d643200296848f1b0d0bd8492902e6701a76d7ade6279a80db39ea7eef55b061013775bc7df3a45ac3026eed48bb242eb52b8e1c631bd5798a4bc006dda6798a4bc08eab0db42b046cb8bd45a47317da58db587b58c006bad426ab57c066cb86236043ec590201a361f50ad8f2eb797a046cb6ec0d4a056c5ebd564ec026d59eb19305ac5efb07019bcec3d94bf6b380f17f1843c0ecf7955aea15302e3a10307b6f58ed0226b561f50a98d486d52b605c0f2360f6deb0b0054c6ac3ea1530a90dab57c0b81e46c068787bc7f3b1800101030206c6ad6ed8c3c72ffefcc7b3c9b5835d4dabd7bd25022e782c710a0d0818103020601030206040c0bfcc2f4f1d422a4f911518acc03e3e313f02d63026672ba3d57291fbb73f39bf3285eceecdab6702962e32760aad5ecc55ab2bb074b11447062c5d649c7a0aad5e4c5de40a2c5d2cc591014b171947062c5d649c7a0dac5e5cd345aec0d2c5521c19b07491716ac093e9cc1cd0792222ee1af8e4fc4abda49b4c67039e420e19f0fb0f170e3f0d187092bd91033a0ff403c502f6260d3af7b1a257600da3deaec9ef427ff9fadd7070381e3db8d7f92eb492d16de97762e999cac536f5564a615324d4f6035638edf52960c10b52c0f844d09b8081ce572901018380010103020601030206040c0818040c0818103008d82e0001030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c0818103008181030d0a31f5c342ac62534d77b0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (33,2,'Yel Laptop','Yel Laptop • Mavi','ELECTRONICS',12420,20,3,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004e94944415478daedddb16ed36a18c761a7ca755430b0327461220b438608d1850b600009713d15523b70012c9550870e2c65efc00d803a64cb0564630021444a953426ceff7b9f673b3af408dbef2f9fedc63ea3f962d901990eec021030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0206020d5b8a58d994c678e28ebb8babc68634346f3c552bac8d829b47a313902562fe6c74d2ce8dc85f6f1894558c08080010143e78b1c590e8f8e1dec6a6eaecf052c5db20f7ddb191fa817332060470e93206040c0965f8acc831518040c0818103008181030206040c0206040c08080a1f3403f6ce8d3cb2ffffa57cf3f3eb57f044c58b7ab7f46c9022629dd5b7f44c6ae81c9abb7979fc50acc60e95a8aadc0c4d76b291630f1f56a58c064d7ab6101030266d045d2222c60b2ebd2b08041c030d0c26811163008181030ce9f9d450b18103008181030206040c0206040c08080e9c5eedf59e52d59020601030266d5e7f7af9c453b7f167070bd590d2360fe5e7b831adecdc268f91570d899b386d52be0eceb5ee7d20838fbae554ac3ff6f91b4fc0a38fb9e73e586d52b60bf5b4a6d58bd026e27cba086b70faf97ff0802deaf45b5c87d69e90ab8d953e2ac86374df1de0bafdbf56b1adb05835fd0fefcf1676f3f642dc577bc1176cb25f7f7d7d752f68980dd8eca9bd71d9c186bd82974d2cd64e78dab3bc13e1170d2af828acfebad9baf610127fd22b7ecbcdeb1e11a16705263e6d53e1170f624559b577d0ab8b539ab33d36b6ea9c805ecf3c2f74f052c270dfb5013b0b931b2f7db340d0b386c629a1cd96d364ac3020e9b15236b8708387b4a5a1ad95eb645c3020e9b8f3646b6c7ad28deb080f326237d647bfffb576e58c09133e1d4d10e1170f634848eac8740042c8cd491f510888025e1e346c30276528a80d99f86dd75abf98926e0768ebadf7b156c58c04d1d6fdf3ca9d6b0805b3bd22e894bed8a03c7d846759ee212b041b7699ee212b0e36a03ed0a011b6e6f11e9dc8536d636d61e16b0812eb5c9ea15b0d9b2e108d8107b9640c06858bd02b6fc7a9e1e019b2d7b8352019b57af9513b049b567ec6401abd7fe41c0a6737ff692fd2c60fc1fc61030bb7da5967a058c8b0e04ccce1b56bb80496d58bd0226b561f50a18d7c308989d372c6c0193dab07a054c6ac3ea1530ae8711301adedccdf5b9800101030206c6ad6ed8a3272ffefcc7c3a36307bb9a56af7b4b045cf058e2141a1030206040c0206040c080807fb9babc7008a93c455660b002fbf8c4fc0858c3989c8d8ce68b65eedffee4f4cc14b2bd776f5e0b58bac8d829b47a3157adaec0d2c5521c19b0749171ea29b47a3175912bb074b11447062c5d641c19b0749171ea35b07a714d17b9024b174b7164c0d245c6a9014fa6337340e78988b86be093d333f5926e329d0d780a39e40aac5eacc39e0786ce1b3900017b9306ce9febacc01a46bd5d93df85fef6fdabe1607f3c7cf0b8f35d6825a3dbd2efc4d233958b6deaad94c2a648a8ed07ac70daeb53c08217a480f189a03701039daf5202020601030206040c0206040c0818103008181030206010b05d000206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c08181030206010302060a0473f00903e369119340ecd0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (34,5,'Güneş Laptop','Güneş Laptop • Toprak','ELECTRONICS',12430,20,42,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004e74944415478daedddb16ed36a18c761a7cad0891b60444c5991d83a052126ae8019a1ac6565e84ad7aa62e622106aa7ceac1d3230b2474ccdc6004288942a694c9cfff73ecf7674e811b6df5f3edb8d7d46cbc5bc03321dd805206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0818040c0818103008181030206040c0206040c0808041c040aa714b1b3399ce1c51d6717d79d6c6868c968bb97491b15368f5627204ac5ecc8f9b58d0b90bede3138bb0800101030286ce1739b21c1fdd38d8d59c5e1d0a58ba641ffab6333e502f6640c08e1c2641c080802dbf1499072b300818103020601030206040c0808041c08080010143e7817ed8d0ab170ffff5af3e7efa66ff0898b06e57ff8c92054c52bab7fe888c5d0393576f2f3f8b1598c1d2b5145b8189afd7522c60e2ebd5b080c9ae57c3020604cca08ba44558c064d7a56101838061a085d1222c60103020609c3f3b8b163020601030206040c0808041c080800101d38bddbfb3ca5bb2040c020604ccaad7ef3f3b8b76fe2ce0e07ab31a46c0fcbdf60635bc9b85d1f22be0b033670dab57c0d9d7bdcea51170f65dab9486ffdf2269f91570f63de7ca0dab57c07eb794dab07a05dc4e96410d6f1f5e2fff1104bc5f8b6a91fbd2d21570b3a7c4590d6f9ae2bd175eb7ebd734b60b06bfa0fdf9e31fde3ecf5a8aef7823ec964beeefafafa5ec1301bb1d9537af3b3831d6b053e8a49bc9ce1b5777827d22e0a45f05159fd75b375fc3024efa456ed979bd63c3352ce0a4c6ccab7d22e0ec49aa36affa14706b735667a6d7dc52910bd8e785ef9f0a584e1af6a12660736364efb7691a1670d8c43439b2db6c9486051c362b46d60e1170f694b434b2bd6c8b86051c361f6d8c6c8f5b51bc6101e74d46fac8f6fef7afdcb0802367c2a9a31d22e0ec69081d590f81085818a923eb2110014bc2c78d8605eca41401b33f0dbbeb56f3134dc0ed1c75bff72ad8b0809b3adebe7952ad6101b776a45d1297da15078eb18dea3cc52560836ed33cc52560c7d506da150236dcde22d2b90b6dac6dac3d2c60035d6a93d52b60b365c311b021f62c8180d1b07a056cf9f53c3d02365bf606a50236af5e2b2760936acfd8c90256affd83804de7feec25fb59c0f83f8c216076fb4a2df50a18171d08989d37ac760193dab07a054c6ac3ea1530ae8711303b6f58d80226b561f50a98d486d52b605c0f236034bcb9d3ab4301030206040c8c5bddb0c74f5ffef98fc747370e7635ad5ef79608b8e0b1c42934206040c0808041c080800101ff727d79e61052798aacc06005f6f189f911b08631391b192d17f3dcbffdc9f98529647befde3c13b07491b15368f562ae5a5d81a58ba5383260e922e3d45368f562ea225760e962298e0c58bac8383260e922e3d46b60f5e29a2e7205962e96e2c880a58b8c53039e4c67e680ce131171d7c027e717ea25dd643a1bf01472c81558bd58873d0f0c9d37720002f6260d9c3fd75981358c7abb26bf0bfde5eb77c3c1fe78f2e841e7bbd04a46b7a5df89a5672a17dbd45b29854d9150db0f58e1b4d7a780052f4801e313416f02063a5fa504040c0206040c0818040c0818103020601030206040c02060bb00040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0818040c0818103008181030206040c0206040c0408f7e0064a73bc53cf7b3620000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (35,2,'İnci Laptop','İnci Laptop • Erik','ELECTRONICS',12440,20,43,3,'SECOND_HAND',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004fd4944415478daeddd316e135b1886e1719455d02059828e661a566151b8420a120d4b409456ca8825d0444aa454aeb20f3774149168706daf800621446214c783edeffccfd35de572c59cf95f9f9989ed3b5a2f571d90e9c4128080010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c080800101838001010302060103a94e5b3a987e327546798cc5edbc8d0319ad972be9226397d0eac5e40858bd981f0fb1a0f314dacb27366101030206040c9d377264391bf74e7635d7770b014b97ec53df76c627eac50c08d899c324081810b0ed9722f360070601030206040c0206040c08181030081810302060e87ca01fb6f4f1c3f74d3ffafce5b9f5113061dddeff77942c6092d27df08fc8d83d3079f50ef267b10373b0746dc57660e2ebb5150b98f87a352c60b2ebd5b080010173d04dd2262c60b2ebd2b08041c070a08dd1262c60103020605c3fbb8a163020601030206040c0808041c0808001013388fd7f67956fc9123008181030f7cd6e66aea25d3f0b38b8deac8611307fefbd410def6763b4fd0a38ecca59c3ea1570f67daf6b69049cfdd42aa5e1ffb749da7e059cfdccb972c3ea15b0df2da536ac5e01b7936550c3bb8737c87f04011fd7a65ae4b9b47405dcec257156c3dba6f8e48dd7e3fa471aad97abdcbf7d3f996efad1d9b8cfbaa13d7f7bdeb5f21db43b6eb9bfd773d835b9be5b6cfad1e2761e9ac0a9d7b023791c35bb996535bc870be3b83571095dfa61b2ebc6fb8b604d049cf4aba0e2f3fae0e16b58c049bfc82d3bafff38700d0b38a931f36a4d049c3d49d5e6559f026e6dceeaccf4238f54e402f67ae1fda702969386bda809d8dc18d9a71d9a86051c36314d8eec2e07a5610187cd8a91b52002ce9e929646769063d1b080c3e6a38d911df0288a372ce0bcc9481fd9c1fffe951b1670e44cb874b42002ce9e86d091f52110010b2375647d0844c092f072a36101bb2845c01c4fc39ebad57c4513703b67ddefbd0a362ce0a6ceb7779e546b58c0ad9d69b7c4a596e2c43976509d4f7109d8a03b349fe212b0f3ea002d85800db76f11e93c8536d60ed60a0bd840973a64f50ad86c3970046c887d9640c06858bd02b6fdfa3c3d02365b568352019b575f2b2760936a652cb280d56b7d10b0e93c9e55b2ce02c6ff610c01b3dfafd452af8071d38180d97bc36a1730a90dab57c0a436ac5e01e37e1801b3f786852d60521b56af80496d58bd02c6fd300246c3dbbbbe5b081810302060e0b4d5037bf1facd9fff7836ee9dec6a5abdef2d1170c173894b6840c080800101838001010302fe65713b770aa93c457660b0037bf9c4fc0858c3989cad8cd6cb55eedffee2f2ca14b2bb4fefdf0958bac8d825b47a3157adeec0d2c5561c19b0749171ea25b47a3175913bb074b11547062c5d641c19b0749171ea3db07a714f17b9034b175b7164c0d245c6a901f793a939a0f38988b87be08bcb2bf592ae9f4c0f780979c81d58bdd8877d1e183adfc80108d83769e0fab9ce0eac61d4db35f95ee8af3fbe190e8ec7ab672f3bef855632ba2dfd9d587aa672b14d7d2ba5b029126afb012b9cf6fa14b0e0052960bc22e84dc040e7ad94808041c08080010183800101030206040c0206040c0818046c0940c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c0ce827876030bb79ac26bf0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (36,5,'Ada Kulaklık','Ada Kulaklık • Yeşil','ELECTRONICS',950,20,44,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004ec4944415478daeddc316e1a4b18c0f10171010e102945246e41911c81caa7f1721a571cc12eb805528a889414881ba488849043d002bbb33bf3fd7e950bbfe7c7ccfcf75b2ff84df6a74302ca34b504206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0818040c08181030081828c2cc12146ab56e3aff776e5e1b0b5b96c9fe74b00ad295b180e9cbf71f2fe7afe7cb45869f78dceefe7ef1f1fe66fd05cc53d166aef753c36762f63b308f743bb6ff36259bc0dc9d6ecef1fbbf216c209bc01433720d64015361ba575f888c052c5d192360e9ca58c04857c6022656ba324ede46926e1ac13b49b7df43ba978c93bf463278ad062670d98735f367a13b67149bc0a1474d7f69e5f91146b109ec2e317dbcbff5f1478519ae0e46b18083d69bf9c4d7f78a04cc00677df0535ef7ab13b07a5f829cec38af54c0d2adf934877de102566f3d27d80a0858bdc51f5c4b21e0b847b69af36a4d041ceba456794c2d4ef2492c07b45c5dbd2e9fd63281475a6f90d962ad4c602732fa2836874de0b1d41b7698583a13d838f2da11f04033c4097e7205dc48bb851ee6f448d7629ac00e9c516c0e0b58bd1a1630eab53e02ae79fc3a9dbdae92212c60f56a58c0ea55af8605ec2c5a378b20e081c7af5398bf614358c02060e3d7f8358405ac5e0d6b58c01ec0584f011bbfd83b011b175855018ff112ee9c8daae1e043d80406011bbf18c20206046cfc1ac20246bd565bc0808007be7f3610c63f8463de459bc0206040c0ee9f71172d601030c6aff517b03f40c3fe0a1810b0fb37bb2060f757d86501030276e7662f040c08181070f26c037b2d60bf74d991dacd2cc1d97cb9387fbd5a37ff7ec3e6b5b14a795c5dffcb0d3a6e775649c09f8f45cb53a5e49cdddedeb5e025cfa4fbf03993f120e95eddc4b019cfa4fbe49993f150e9ca38c5798875f958b2937abb3d7feaedfcba1ce441f4d4ecd5701df5f6b7bf02aeb95e0d8f6dc542353c55af866baa375ac353f56ab8b27a43353c7562346c2f92b791ea70e37d88684f47ec451126fbd3c125bffd5b882d8f8e3787ed855be8515cec1ffe4eec8580735cf2ef3d076dbedf6fc2f642c080807bb80d73f3662f045cf9bb08eea2ed8580010183800101030206040c0206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c080800101838001010302066206bc796dc2fe747b11642f4c601070b1e6cb45b67f0a7b21e032ee9ddc3fdb0b018ff4c26ffcda0b018feb02dcfe1cb4f94ee3d75e643373aa2e4fc371bb73b1b7170599ec4f8708af73b56efcc6652fdc427b82a25e7b21e01acf8d7aed85804b3d37eab517022ef5dca8d75e08b8d473a35e7b913c854e053e0e95aebd1070914747baf642c0e59d1eddda0b0103c9432c40c0206040c040f2e78423f5fbe7af382ff6cbb7af763c790aad375c11042c48c10b589f285cc04245d88102562c7a2e2f60dda2e42203962e324e3ec801c953687318dc422b19dd7a1b49cf781bc90739c00739148e3e052c780429605704bd091848fe8f1c8080010183800101030206040c0206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183808162fc01daf08dff069fe7060000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (37,2,'Kuzey Kulaklık','Kuzey Kulaklık • Kiremit','ELECTRONICS',960,20,45,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004ec4944415478daeddc3d721a4b1480d1869a0d38f61a481cb2062f832ab40556a02d882a96a135103a2125751599431202272eacb230c5cf4c4f77df7322057a4f8feefee68e06f426c7c33e01759a5a021030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c54a1b30495daae16bdff3be7af1b0b5b97c9f1b0b70ad295b18019caecfbcbf9ebf5ec94e1272e777f6ecd76ef6fd65fc03c156de67aff69f84ccc7e07e6916e4bfb6f53b209ccdde9e61cbfff1bc206b2094c3523d74016300da67bf185c858c0d295310296ae8c058c74652c6062a52be3e46d24e9a602de49bafe1ed2bd649cfc3592c16b353081eb3eac993f0bdd3ba3d8040e3d6a864b2bcf8f308a4d60778969f7fe36c41f1566b83a18c5020e5a6fe613dfde2b1230239cf5d14f79dbaf4ec0ea7d0972b2e3bc52014bb7e5d31cf6850b58bded9c602b2060f5567f702d8580e31ed966ceab351170ac93dae431b538c927b11cd07af5f5ba7c5acb042eb4de20b3c55a99c04e64f4516c0e9bc0a5d41b7698583a13d838f2da11f04833c4097e7205dc48bb851ee7f448d7629ac00e9c516c0e0b58bd1a1630eab53e026e79fc3a9d83ae92212c60f56a58c0ea55af8605ec2c5a378b20e091c7af5398bf614358c02060e3d7f8358405ac5e0d6b58c01ec0584f011bbfd83b011b1758550197780977ce8a6a38f810368141c0c62f86b08001011bbf86b08051afd5163020e091ef9f0d84f28770ccbb681318040c08d8fd33eea2050c02c6f8b5fe02f60768d85f01030276ff661704ecfe0abb2c6040c0eedcec8580010103024e9e6d60af05ec972e3bd2bace129cad67a7f3d7dbd5e2f337cc5f3756298f8bebbf9efdfd7ab9737405fca9db1b4f959273767b7dd78297dc49f7e17326e351d2bdb8896133eea4fbe49993f158e9ca38c57988f5f1b1642ff5f67bfed4dbfb7539c883e8a9d9abe136ea1d6e7f05dc72bd1a2e6dc542353c55af865baa375ac353f56ab8b17a43353c7562346c2f92b791da70e57d88684f47ec451526c7c3de25fff6b7106f3c3ade1cb6176ea18bb8d83ffc9dd80b01e7b8e4df7b0e6ef97ebf09db0b0103021ee036cccd9bbd1070e3ef22b88bb6170206040c0206040c081810300818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c08188819f0fc7513f6a7db8b207b61028380abb59e9db2fd53d80b01d771efe4fed95e08b8d00bbff16b2f045cd605f8f67370cb771abff6229bcea9fa781a96bbcec5de5e5464723cec23bcceed6ae1372e7be116da1314f5da0b01b7786ed46b2f045cebb951afbd1070ade746bdf642c0b59e1bf5da8be42974aaf071a874ed8580ab3c3ad2b51702aeeff4e8d65e0818481e6201020601030206923f272cd48f9fbfe2bcd86f5fbfd8f1e429b4de704510b020052f607da270010b1561070a58b1e8b9be80758b92ab0c58bac838f92007244fa1cd61700bad6474eb6d243de36d241fe4001fe45038fa14b0e011a4805d11f4266020f93f72000206040c0206040c081810300818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206aaf11b14409bdc7a8186590000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (38,5,'Yel Kulaklık','Yel Kulaklık • Mavi','ELECTRONICS',970,20,46,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004e94944415478daeddcbf711a4d18c0e185a10ec66ec001053875a084024829820a288294024814285501046ec01e02320a2073a0198dc663e1e3cfededeefb3c91037d96d9dddfbda7037da3e3e99c803a8d2d010818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206aa30b104955aac360fff3bb7eba585adcbe8783a5b05e9ca58c0f4e5fb8fa7f73f4f67f30cdff1b0dfbdfde1f5e5d9fa0b98bba2cd5cef5f0dbf13b39f81b9a5dbd2fe6d4a3681b93add9ce3f7b3216c209bc05433720d6401d360baff7c213216b074658c80a52b6301235d190b9858e9ca38791b49baa98077922ebf87742d1927bf8d64f05a0d4ce0ba0f6be6cf423f9c516c02871e35fda595e75b18c526b0bbc4f4faf2dcc72f1566b83a18c5020e5a6fe613dfde2b1230039cf5c14f79dbaf4ec0ea7d0a72b2e3bc52014bb7e5d31cf6850b58bded9c602b2060f5567f702d8580e31ed966ceab351170ac93dae431b538c927b11cd07a3dea75f9b496095c68bd41668bb532819dc8e8a3d81c36814ba937ec30b17426b071e4b523e0816688137ce70ab891760b3dcce991aec534811d38a3d81c16b07a352c60d46b7d04dcf2f8753a7b5d254358c0ead5b080d5ab5e0d0bd859b46e1641c0038f5fa7307fc386b08041c0c6aff16b080b58bd1ad6b0803d80b19e02367eb17702362eb0aa022ef112ee9c15d570f0216c0283808d5f0c61010302367e0d6101a35eab2d6040c003df3f1b08e50fe19877d12630081810b0fb67dc450b18048cf16bfd05ec17d0b0bf020604ecfecd2e08d8fd157659c08080ddb9d90b01030206049c3cdbc05e0bd80f5d76a475a3e3e9ecaafc663a9b5ffe82ed7ae9c4e4b1586d2e7fc161bf13bc803b75abe472baed5eb280db0ff88674655c4eba97331670cb01df99ae8ccb49f7b38c83043c566f39e74fbd77fab8b3411e44877b0afdd87a355cdabaf5b1bf026eb95e0d97b662a11a1eab57c32dd51bade1b17a35dc58bda11a1e3b311ab617f59a3852a9dbe77ba23d1db117c9fbc0155df2fffbd1bcab8e8e3787ed855be8222ef6377f25f642c0392ef9d79e832e5fef27617b216040c03ddc86b979b317026efc5d0477d1f642c0808041c08080010103020601030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c080800101033103deae9761bfbbbd08b217263008b85ad3d93cdb7f85bd10701df74eee9fed85800bbdf01bbff642c0655d80bb9f832e5f69fcda8b6c264ed5c7d370d8ef5ceced454546c7d339c2eb5cac367ee2b2176ea13d4151afbd10708be746bdf642c0b59e1bf5da0b01d77a6ed46b2f045cebb951afbd489e42a70a1f874ad75e08b8caa3235d7b21e0fa4e8f6eed858081e4211620601030206020f975c242fdfafd33ce8bfdfae59b1d4f9e42eb0d5704010b52f002d6270a17b0501176a080158b9eeb0b58b728b9ca80a58b8c930f7240f214da1c06b7d04a46b7de46d233de46f2410ef0410e85a34f010b1e410ad815416f020692ff2307206040c0206040c0808001018380010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c02060a01a7f005463a0a96d2be9520000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (39,2,'Güneş Kulaklık','Güneş Kulaklık • Toprak','ELECTRONICS',980,20,47,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004e44944415478daeddcaf725a4d18c0e18541a07a1395b5d5a8de08838c4523d0d848861b8942d746207a0f4c15b88acc64329d861efe9c3dbbfb3e8faac8d794ddfd9df7e440bed1f97848409dc69600040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0818040c0818103008181030206040c0206040c080800101838001010302060103559858824aedd68b87ff9df3d5d6c2d665743e1eac8274652c60faf2edc7d3fb9f97b35386efb8d94fdffef0faf26cfd05cc5dd166aef7af86df89d9cfc0dcd26d69ff36259bc05c9d6ecef1fbd91036904d60aa19b906b2806930dd7fbe10190b58ba3246c0d295b18091ae8c054cac74659cbc8d24dd54c03b4997df43ba968c93df463278ad062670dd8735f367a11fce283681438f9afed2caf32d8c6213d85d627a7d79eee3970a335c1d8c620107ad37f3896fef15099801cefae0a7bced572760f53e0539d9715ea980a5dbf2690efbc205acde764eb01510b07aab3fb89642c0718f6c33e7d59a0838d6496df2985a9ce493580e68bd1ef5ba7c5acb042eb4de20b3c55a99c04e64f4516c0e9bc0a5d41b7698583a13d838f2da11f04033c409be7305dc48bb851ee6f448d7629ac00e9c516c0e0b58bd1a1630eab53e026e79fc3a9dbdae92212c60f56a58c0ea55af8605ec2c5a378b20e081c7af5398bf614358c02060e3d7f8358405ac5e0d6b58c01ec0584f011bbfd83b011b1758550197780977ce8a6a38f810368141c0c62f86b08001011bbf86b08051afd5163020e081ef9f0d84f28770ccbb681318040c08d8fd33eea2050c02c6f8b5fe02f60b68d85f01030276ff661704ecfe0abb2c6040c0eedcec8580010103024e9e6d60af05ec872e3bd2bad1f97870557eb39c9d2e7fc17cb57562f2d8ad1797bf60b39f0a5ec09dba557239dd762f59c0ed077c43ba322e27ddcb190bb8e580ef4c57c6e5a4fb59c641021eabb79cf3a7de3b7ddcd9200fa2c33d857e6cbd1a2e6dddfad85f01b75caf864b5bb1500d8fd5abe196ea8dd6f058bd1a6eacde500d8f9d180ddb8b7a4d1ca9d4edf33dd19e8ed88be47de08a2ef9fffd68de5547c79bc3f6c22d741117fb9bbf127b21e01c97fc6bcf4197aff793b0bd103020e01e6ec3dcbcd90b0137fe2e82bb687b216040c0206040c0808001018380010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c08080819801cf57dbb0dfdd5e04d90b1318045cade5ec94edbfc25e08b88e7b27f7cff642c0855ef88d5f7b21e0b22ec0ddcf4197af347eed453613a7eae369d8eca72ef6f6a222a3f3f110e175eed60b3f71d90bb7d09ea0a8d75e08b8c573a35e7b21e05acf8d7aed85806b3d37eab51702aef5dca8d75e244fa153858f43a56b2f045ce5d191aebd10707da747b7f642c040f2100b10300818103090fc3a61a17efefa1de7c57efffac58e274fa1f5862b828005297801eb13850b58a8083b50c08a45cff505ac5b945c65c0d245c6c9073920790a6d0e835b6825a35b6f23e9196f23f92007f82087c2d1a780058f2005ec8aa0370103c9ff9103103020601030206040c0808041c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030508d3fccc7a797d454abc00000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (40,5,'İnci Kulaklık','İnci Kulaklık • Erik','ELECTRONICS',990,20,48,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c000004e34944415478daeddc3f6e1a4d18c0e101718a9414e9d2700f576eb903122d352d1277a075e57bd0a44b41196a38410a4b9665c578f9b3b333f33e4f95c25f1c66e6b7ef7ac1dfe87c3c25a04e634b000206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c0808001018380812a4c2c41a5368bf5c3ffcee5766561eb323a1f4f5641ba3216307d993d3dbfff793e9d65f88ebbc3feed0ffbd717eb2f60ee8a3673bd9f1a7e27663f03734bb7a5fddb946c027375ba39c7ef5743d8403681a966e41ac802a6c174fffb42642c60e9ca18014b57c60246ba321630b1d29571f23692745301ef245d7e0fe95a324e7e1bc9e0b51a98c0751fd6cc9f857e38a3d8040e3d6afa4b2bcfb7308a4d60778969fffad2c72f1566b83a18c5020e5a6fe613dfde2b1230039cf5c14f79dbaf4ec0ea7d0e72b2e3bc52014bb7e5d31cf6850b58bded9c602b2060f5567f702d8580e31ed966ceab351170ac93dae431b538c927b11cd07a3dea75f9b496095c68bd41668bb532819dc8e8a3d81c36814ba937ec30b17426b071e4b523e0816688137ce70ab891760b3dcce991aec534811d38a3d81c16b07a352c60d46b7d04dcf2f8753a7b5d254358c0ead5b080d5ab5e0d0bd859b46e1641c0038f5fa7307fc386b08041c0c6aff16b080b58bd1ad6b0803d80b19e02367eb17702362eb0aa022ef112ee9c15d570f0216c0283808d5f0c61010302367e0d6101a35eab2d6040c003df3f1b08e50fe19877d12630081810b0fb67dc450b18048cf16bfd05ec17d0b0bf020604ecfecd2e08d8fd157659c08080ddb9d90b01030206049c3cdbc05e0bd80f5d76a475a3f3f1e4aafc663e9d5dfe82e576e5c4e4b159ac2f7fc1eeb017bc803b75abe472baed5eb280db0ff88674655c4eba97331670cb01df99ae8ccb49f7ab8c83043c566f39e74fbd77fab8b3411e44877b0afdd87a355cdabaf5b1bf026eb95e0d97b662a11a1eab57c32dd51bade1b17a35dc58bda11a1e3b311ab617f59a3852a9dbe77ba23d1db117c9fbc0155df2bffd68de5547c79bc3f6c22d741117fb9bbf127b21e01c97fc6bcf4197aff793b0bd103020e01e6ec3dcbcd90b0137fe2e82bb687b216040c0206040c0808001018380010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c080808198012fb7abb0dfdd5e04d90b1318045cadf97496edbfc25e08b88e7b27f7cff642c0855ef88d5f7b21e0b22ec0ddcf4197af347eed453613a7eae369d81df62ef6f6a222a3f3f114e1756e166b3f71d90bb7d09ea0a8d75e08b8c573a35e7b21e05acf8d7aed85806b3d37eab51702aef5dca8d75e244fa153858f43a56b2f045ce5d191aebd10707da747b7f642c040f2100b10300818103090fc3a61a17efffd13e7c5fefaf1d38e274fa1f5862b828005297801eb13850b58a8083b50c08a45cff505ac5b945c65c0d245c6c9073920790a6d0e835b6825a35b6f23e9196f23f92007f82087c2d1a780058f2005ec8aa0370103c9ff9103103020601030206040c0808041c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c081810300818103020601030508d7f1437a03f79eda0660000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (41,2,'Ada Bluetooth Hoparlör','Ada Bluetooth Hoparlör • Yeşil','ELECTRONICS',650,20,49,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c0000058c4944415478daeddd3d6e13411880e109a2a2e3004814441c211d0517a04849833801378873034e80682853e402147439020a050a650a94869a221446f1cf7a677766bed9e72913db24835fbe59afd71cdddcdd2620a6479600040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0818040c0818103008181030206040c0206040c080808194527a6c090a3b3d5ff5fd0b5e9cadfc2d1773e4bf17d5ad92058c7465ec1858bd5600017bee5a0701e3596b3504ecf98a3511b067aa9541c09ea3d647c078765a250103023658ac958001010302b627b4622497132ed4ef6fdfb77debe9ab97d647c0448a76dbcdc42c60c2a4bbed8e321630c1d29571f222161dd43bd3a36102533a36a3d804266abd46b180095faf86054c0f5d6958c0c42e4ac30206046cfc561a868670721a892a155d5f5d3efce2f1c99b117fba134b02a69c8de9ae7f6b44c60898d9c7ef8e74733236841d035373f04e727b04cc5ce3775c8dc3efe5d52c01d3caec3587050c0898aae3d71016304b791385c36001d3dcf83584050c0818103008181030206040c01d9aeac24017180a9889b576059f2b0a054c8b43d8f8153020608a8f50e357c0d43fec1cd7e1f07b390016306dcd61b337f9503b0a0ce1e1d7f1dd37b9f7d2a243d3357e054ce9513cd5e7422360ca0de1c95b357e1d0313b522f50a1810b0215c7c181abf02266a51ea153051bb52af80895a977a93d34814686cf20f6a96ae094cd451ac5e139890a358ba022664c6d215302deea877c42c5a01e36c13c98b58808041c080800101030286e43412810c7c3b87f34c022658b4dbee22660113a3dbdd8fa364011329dd8d0f2b6301132c5d190b98f0e9ca58c0844f57c6c979603aa8b7a99f0101ab57c3b6d02c3518db691398f0e3ce281630b10bd1b08089dd8686054cec2a342c6040c0c6af9f59c02841c30266710d6858c040f24e2ce3eb9febabcb6ddf3a3e7933c76fe11d5a0266c66e1fde668e9211b0f13b57ba1bef3255c686b06360cad53bc97d31818ddf6ae94e3e8a0d6113986ac3d3281630e5c6ef1cbde53fa673c202a6e6b43487050c242f62d93f670dc93f5fdf3ffce293d79f863c7ece0b5a5eca123059f56e4c77fd5b7b33ce6c185b6846da51ef41b741c0941ebfc3cbdc7b4baf660998a2275a0e9dabf3cd612793044c2a50a3bdb480097feed72e5ac0c41bbf86b080010103020601030206040c08b87343ae319ae3be0898a1ca5f1ee4822401d3f410367e05cc61e6bbd8fdd01ae7abd705fd0266cc9e7678937b6f69ff2c601add4bdb39271fa943ad21bcf722a1fb3e477f2696f12b60f61c22e65cf23ea4e19c319b59af03605b6840c0ce0927e77e054c93275ae6282dff31ed9f054c9d86cddee4452c8abd94b55e5de687574d95aef16b0253ba4083d704a6e6101e3d8aa74dd7f81530938de21d251bb902a6c5215cb152e3d7313020601718faf9058c06d42b603a2f41bd0206046c08fb69058c2ad42b603a6f43bd02266a21ea4dde89c5c04ee6789396744d6016d78c7a054cd472d46b0b4dc8edb474054cc88ca52b6042662c5d01133263e946747473776b1526717abeaaf2e766965cabdb8bb395e78c09cc7f050e8cd9b015304e3b919c07ee873da1b51230206083c52a0918cf4eeb2360cf51ac4c721eb8b45f3f7ee6dcfdc397cfd670ddc7b7ef72eefeecc5736bb8e8803383d470c57a05df7fc0e5fbd470b3f52ea7f07801b719aa8663d5db4dd801020e57ac8c83a61bb1e77603eea3db0596dc47b7514a6e31e05ed345c6c97960c0161a6ca1958c6e05ac6714eb8d1cc2c61b3992b752a24f010b1e410ad8bf087a43c0905cd00f0818103020601030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c081810302060e8d05f97a1685cd8b98e0e0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (42,5,'Kuzey Bluetooth Hoparlör','Kuzey Bluetooth Hoparlör • Kiremit','ELECTRONICS',660,20,50,3,'SECOND_HAND',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c0000058c4944415478daedddaf6e14411cc0f12941101c1a5d89c134a9e405fa0ea409068be813546031240defd0174036a9c1205b4b5287a30804a28823bd3f7b3bbb33f39bfd7c647b772dc37df9cddede1e07f777b70988e989250001030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c0818103008181030206020a5949e5a82c2aece4efbfe031e9f5ff85b2ee6c07f2faa5b250b18e9cad831b07aad0002f6dcb50e02c6b3d66a08d8f3156b2260cf542b83803d47ad8f80f1ecb44a0206046cb0582b01030206046c4f68c5482e275ca877df37feb57e7ef5c7fa089848d16eba9998054c987437dd51c6022658ba324e5ec4a2837a677a344c604ac766149bc044add7281630e1ebd5b080e9a12b0d0b98d8456958c080808ddf4ac3d0104e4e2351a5a29bebcbc75f3c3c3a19f1d39d581230e5ac4d77f55b233246c0cc3e7eb7a49b93b121ec18989a837792db2360e61abfe36a1c7e2faf6609985666af392c6040c0541dbf86b08059ca9b281c060b98e6c6af212c6040c0808041c0808001010302eed0541706bac050c04cacb52bf85c5128605a1cc2c6af800101537c841abf02a6fe61e7b80e87dfcb01b080696b0e9bbdc987da5160080fbf8eefa1c99d9716ed9baef12b604a8fe2a93e171a01536e084fdeaaf1eb1898a815a957c080800de1e2c3d0f81530518b52af8089da957a054cd4bad49b9c46a24063937f50b3744d60a28e62f59ac0841cc5d21530213396ae80697147bd2566d10a18679b485ec402040c0206040c0818103024a7910864e0db399c671230c1a2dd7417310b9818dd6e7f1c250b9848e9ae7d58190b9860e9ca58c0844f57c602267cba324ece03d341bd4dfd0e0858bd1ab68566a9c1d84e9bc0841f7746b180895d8886054cec36342c606257a161010302367efdce0246091a16308b6b40c30206927762195fffdc5c5f6efad6e1d1c91c7f0aefd012303376fbf83673948c808ddfb9d25d7b97a93236841d0353aede49ee8b096cfc564b77f2516c089bc0541b9e46b18029377ee7e82dff319d13163035a7a5392c60207911cbfe396b48fefafaf6f1179fbff932e4f1735ed0f2529680c9aa776dbaabdfda997166c3d84233d2967af7ba0d02a6f4f81d5ee6ce5b7a354bc0143dd1b2ef5c9d6f0e3b99246052811aeda5054cf873bf76d10226def83584050c0818103008181030206040c09d1b728dd11cf745c00c55fef22017240998a687b0f12b60f633dfc5eefbd6385fbd2ee8173063f6b4c39bdc794bfb6701d3e85edace39f9481d6a0de19d17093df439fa33b18c5f01b3e31031e792f7210de78cd9cc7a1d00db420302764e3839f72b609a3cd1324769f98f69ff2c60ea346cf6262f6251eca5acd5ea323fbc6aaa748d5f1398d2051abc26303587f0e8513c6dbac6af80996c146f29d9c815302d0ee18a951abf8e810101bbc0d0ef2f6034a05e01d37909ea1530206043d86f2b6054a15e01d3791bea1530510b516ff24e2c067632c79bb4a46b02b3b866d42b60a296a35e5b68426ea7a52b6042662c5d01133263e90a9890194b37a283fbbb5bab3089abb3d32a3f37b3e45add1e9f5f78ce98c0fc57e0c0980d5b01e3b413c979e07ed8135a2b0103023658ac9280f1ecb43e02f61cc5ca24e7814bfbf6e367cedd7f7ffa600d573d7bff31e7eeaf5fbeb0868b0e3833480d57ac57f0fd075cbe4f0d375bef720a8f17709ba16a3856bddd841d20e070c5ca3868ba117b6e37e03eba5d60c97d741ba5e41603ee355d649c9c07066ca1c1165ac9e856c07a46b1dec8216cbc9123792b25fa14b0e011a480fd8ba037040cc905fd8080010103020601030206040c0206040c081810300818103020601030206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c0808001010302860efd05befb6c859c9d53ef0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (43,2,'Yel Bluetooth Hoparlör','Yel Bluetooth Hoparlör • Mavi','ELECTRONICS',670,20,51,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c0000058c4944415478daeddd2d7214411880e10e85e21014885804269e0b8403445195e20c112844ce40a50a9503900be06322b0115088b858aae210412c95fd999d9ee9eeafe77964b2bb24cdbe7c3d3b3bcbc1ddfd4302627a660940c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c0206040c08184829a5e796a0b093b38bbe7fc1cbf3537fcbc51cf8ef4575ab6401235d193b0656af1540c09ebbd641c078d65a0d017bbe624d04ec996a6510b0e7a8f511309e9d5649c080800d166b256040c08080ed09ad18c9e5840bf5fbe6dba66fbd7cfbdefa089848d16eba9998054c987437dd51c6022658ba324e5ec4a2837a677a344c604ac766149bc044add7281630e1ebd5b080e9a12b0d0b98d8456958c080808ddf4ac3d0104e4e2351a5a2dbebaba75f3c3c3a1ef1a73bb12460ca599beeeab746648c80997dfc6e4937276343d831303507ef24b747c0cc357ec7d538fc5e5ecd1230adcc5e7358c08080a93a7e0d6101b3943751380c1630cd8d5f4358c0808001018380010103020604dca1a92e0c7481a18099586b57f0b9a250c0b438848d5f010302a6f808357e054cfdc3ce711d0ebf97036001d3d61c367b930fb5a3c0101e7e1ddf63933b2f2dda375de357c0941ec5537d2e3402a6dc109ebc55e3d73130512b52af8001011bc2c587a1f12b60a216a55e0113b52bf50a98a875a937398d4481c626ffa066e99ac0441dc5ea358109398aa52b6042662c5d01d3e28e7a4bcca21530ce3691bc88050818040c081810302060484e2311c8c0b77338cf24608245bbe92e62163031baddfe384a163091d25dfbb0321630c1d295b180099fae8c054cf874659c9c07a6837a9bfa1910b07a356c0bcd5283b19d3681093fee8c620113bb100d0b98d86d6858c0c4ae42c30206046cfcfa99058c12342c6016d78086050c24efc432befeb9bdbedaf4adc3a3e3397e0befd012303376fbf43673948c808ddfb9d25d7b97a93236841d0353aede49ee8b096cfc564b77f2516c089bc0541b9e46b18029377ee7e82dff319d13163035a7a5392c60207911cbfe396b48fef9fee1e9175fbcfb3ae4f1735ed0f2529680c9aa776dbaabdfda997166c3d84233d2967af7ba0d02a6f4f81d5ee6ce5b7a354bc0143dd1b2ef5c9d6f0e3b99246052811aeda5054cf873bf76d10226def83584050c0818103008181030206040c09d1b728dd11cf745c00c55fef22017240998a687b0f12b60f633dfc5eefbd6385fbd2ee8173063f6b4c39bdc794bfb6701d3e85edace39f9481d6a0de19d17093df639fa33b18c5f01b3e31031e792f7210de78cd9cc7a1d00db420302764e3839f72b609a3cd1324769f98f69ff2c60ea346cf6262f6251eca5acd5ea323fbc6aaa748d5f1398d2051abc26303587f0e8513c6dbac6af80996c146f29d9c815302d0ee18a951abf8e810101bbc0d0cf2f6034a05e01d37909ea1530206043d84f2b6054a15e01d3791bea1530510b516ff24e2c067632c79bb4a46b02b3b866d42b60a296a35e5b68426ea7a52b6042662c5d01133263e90a9890194b37a283bbfb07ab308993b38b2a7f6e66c9b5babd3c3ff59c3181f9afc081311bb602c6692792f3c0fdb027b4560206046cb0582501e3d9697d04ec398a9549ce0397f6f3d78f9cbb7ffa726d0d577dfe789473f7d7afde58c345079c19a4862bd62bf8fe032edfa7869bad773985c70bb8cd50351cabde6ec20e1070b862651c34dd883db71b701fdd2eb0e43eba8d52728b01f79a2e324ece0303b6d0600bad64742b603da3586fe41036dec891bc95127d0a58f00852c0fe45d01b0286e4827e40c0808001018380010103020601030206040c0818040c0818103008181030206040c0206040c0808001018380010103020601030206040c0818040c0818103020601030206040c0206040c0808001014387fe02ea0b6aa89b54ce630000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (44,5,'Güneş Bluetooth Hoparlör','Güneş Bluetooth Hoparlör • Toprak','ELECTRONICS',680,20,3,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c0000058f4944415478daeddd316e13411480e109a240145c02b9a4437247c1057200aa90132051a7488dc409422a0e900b50d045a2a38a22ee105120d251401194d85eefecccce9bfdbe92d8262cfbf3c6995d73707b739580981e3904206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c08080010103020601030206040ca494d26387a0b2f3d3e3beff80472767fe96ab39f0df8bea56c90246ba32f61e58bd8e000276ee3a0e02c659eb6808d8f98a63226067aa2383809da38e8f8071763a4a0206046cb038560206040c08d89ad01123b99d70a13e7c7db2e94bef5ffd767c044ca468373d4ccc02264cba9b9e286301132c5d19273fc4a2837a0bbd1a2630b563338a4d60a2d66b140b98f0f56a58c0f4d09586054ceca2342c6040c0c6ef4cc3d0104eb69198a5a2ebcb8bfbbfb85a1f8ef8dd6d2c09987a1e4cf7ee9746648c2534c5c7eff5e5c5967af77d9885b4806962f04ef278044ca9f13baec6e1cf3284054c2bb3d71c16302060661dbf86b08059ca4514de060b98e6c6af212c6040c0808041c0808001010302eed0543706bac150c04cacb5dbe8ddd62f605a1cc2c6af800101537d841abf0266feb79de33a1cfe2c6f80054c5b73d8ec15306dfdec77b53e1c92e5c08719bfc9c7ca32d7289eea73a11130b94378c4cdf453b56afc5a4213b522f50a1810b0215c7d181abf02266a51ea153051bb52af80895a977a936d242a3436f907354bd70426ea2856af094cc8512c5d01133263e90a981657d45b6216ad80b1db44f2432c40c0206040c08080010143b28d4420032fe7b0cf24608245bbe92962163031baddfe3a4a163091d27df065652c6082a52b6301133e5d190b98f0e9ca38d907a6837a9bfa1e10b07a356c09cd5283b19c3681093fee8c620113bb100d0b98d86d6858c0c4ae42c30206046cfcfa9e058c12342c6016d78086050c245762195fff5c5f5e6cfad26a7d58e24fe10a2d0153b0dbfb8f29513296d0c6efc87487d49bf914ef8405cc3c83b7c47311b0f15b7bf0961bc586b080996d781ac502a6deb02ad15bfe6b1ac20266ce69690e0b1848f681ad9fb386e4af2f6fefffe2d3d79f86bc7ece16b18b3a044c56bd0fa67bf74b3b33ce6c184b6846da52ef5e8f41c0d41ebfc3cbdcf9483fcd123055375af69dabe5e6b0cd2401932ad4682d2d60c2effd5a450b9878e3d7101630206040c0206040c080800101776ec83d46259e8b8019aafeed416e4812304d0f61e357c0eca7dccdeefbd658ae5e37f40b98316bdae14dee7ca4f5b38069742d6de59c7ca40e730de19d3709fded73f4676219bf0266c75bc49c5bde87349c336633ebf506d8121a10b03de164ef57c034b9d152a2b4fcd7b47e1630f3346cf60a98dac36ab53ecc0f6f9217317e05cc0cc3d3e01530f38fac115374aac16bfc26fbc04c3b8ab76c141bb902a6958b3a1aa9d4f8b5840604ec0643dfbf80d1807a054ce725a857c080800d61dfad8051857a054ce76da857c0442d44bdc995580ceca4c4455ad23581595c33ea153051cb51af25342197d3d21530213396ae800999b174054cc88ca51bd1c1edcd95a33089f3d3e3597edfcc92e7eaf6e8e4cc396302f35f810363366c058c6d27927de07e58133a560206046cb0384a02c6d9e9f808d8398a2393ec03d7f6edc7cf9ca77ffffcce31bcebc59b8f394f7ff9fc9963b8e8803383d4f08cf50abeff80ebf7a9e166eb5d4ee1f1026e33540dc7aab79bb003041cae5819074d3762cfed06dc47b70b2cb98f6ea394dc62c0bda68b8c937d60c0121a2ca1958c6e05ac6714eb420e61e3428ee4524af42960c1234801fb17416f0818921bfa0101030206040c0206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0808041c08080010183800101030206040c1dfa03ea176bb046fe808c0000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO products (id,seller_id,name,description,category,base_price,vat_percent,stock_quantity,stock_threshold,product_condition,image_data,created_at) VALUES (45,2,'İnci Bluetooth Hoparlör','İnci Bluetooth Hoparlör • Erik','ELECTRONICS',690,20,0,3,'NEW',X'89504e470d0a1a0a0000000d4948445200000140000000f00802000000fe4f2a3c0000058d4944415478daeddd216f14411880e12941f113902487c360ce93a0ab7028fe40931a447505a649ff000a87aa26c1d76070344152dd0a340244497b777b3b3bb3f3cd3e8fa4774759f6e59bebec1e07b7d7370988e99143000206040c0818040c0818103020601030206040c0206040c08080010183800101030206040c0206040c0818040c0818103020601030206040c0404a293d76082a3b3b3aedfb0f787c7ee26fb99a03ffbda86e952c60a42b63ef81d5eb082060e7aee320609cb58e86809daf38260276a63a3208d839eaf8081867a7a3246040c0068b63256040c08080ad091d3192db0917ead3cf6f9bbef4f6d94bc747c0448a76d3c3c42c60c2a4bbe989321630c1d29571f2432c3aa8b7d0ab6102533b36a3d804266abd46b180095faf86054c0f5d6958c0c42e4ac30206046cfcce340c0de1641b89592abababcb8ff8babf5e188dfddc69280a9e7c174ef7e6944c65842537cfc5e5d5e6ca977df8759480b982606ef248f47c0941abfe36a1cfe2c4358c0b4327bcd6101030266d6f16b080b98a55c44e16db080696efc1ac20206040c0818040c0818103020e00e4d7563a01b0c05ccc45abb8dde6dfd02a6c5216cfc0a181030d547a8f12b60e67fdb39aec3e1cff20658c0b43587cd5e01d3d6cf7e57ebc321590e7c98f19b7cac2c738de2a93e171a01933b8447dc4c3f55abc6af2534512b52af8001011bc2d587a1f12b60a216a55e0113b52bf50a98a875a937d946a24263937f50b3744d60a28e62f59ac0841cc5d21530213396ae80697145bd2566d10a18bb4d243fc402040c0206040c0818103024db480432f0720efb4c022658b49b9e22660113a3dbedafa364011329dd075f56c6022658ba321630e1d395b180099fae8c937d603aa8b7a9ef0101ab57c396d02c3518cb691398f0e3ce281630b10bd1b08089dd8686054cec2a342c6040c0c6afef59c02841c30266710d6858c040722596f1f5cfd5e5c5a62fadd68725fe14aed0123005bbbdff98122563096dfc8e4c7748bd994ff14e58c0cc33784b3c17011bbfb5076fb9516c080b98d986a7512c60ea0dab12bde5bfa6212c60e69c96e6b08081641fd8fa396b48fefefaeefe2f3e79f571c8ebe76c11bba843c064d5fb60ba77bfb433e3cc86b18466a42df5eef518044cedf13bbccc9d8ff4d32c015375a365dfb95a6e0edb4c1230a9428dd6d20226fcdeaf55b48089377e0d6101030206040c0206040c08181070e786dc6354e2b90898a1eadf1ee4862401d3f410367e05cc7ecaddecbe6f8de5ea7543bf8019b3a61ddee4ce475a3f0b9846d7d256cec947ea30d710de7993d0df3e477f2696f12b6076bc45ccb9e57d48c3396336b35e6f802da10101db134ef67e054c931b2d254acb7f4deb6701334fc366af80a93dac56ebc3fcf0267911e357c0cc303c0d5e0133ffc81a3145a71abcc66fb20fccb4a378cb46b1912b605ab9a8a3914a8d5f4b6840c06e30f4fd0b180da857c0745e827a050c08d810f6dd0a1855a857c074de867a054cd442d49b5c89c5c04e4a5ca4255d1398c535a35e0113b51cf55a421372392d5d01133263e90a9890194b57c084cc58ba111ddc5edf380a93383b3a9de5f7cd2c79ae6e8fcf4f9c332630ff15383066c356c0d87622d907ee8735a163256040c0068ba324609c9d8e8f809da33832c93e706ddf7ffdc879fa970f9f1dc3bb5ebf7f93f3f4174f9f3b868b0e3833480dcf58afe0fb0fb87e9f1a6eb6dee5141e2fe03643d570ac7abb093b40c0e18a9571d07423f6dc6ec07d74bbc092fbe8364ac92d06dc6bbac838d907062ca1c1125ac9e856c07a46b12ee410362ee4482ea5449f02163c8214b07f11f4868021b9a11f1030206040c0206040c0808041c08080010103020601030206040c0206040c0818103008181030206040c0206040c0808041c08080010103020601030206040c0818040c0818103008181030206040c0d0a13f50006b3a73c9c4960000000049454e44ae426082','2026-07-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (6,2,1);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (1,6,'Ayşe Şen','VISA','card_pbkdf2_sha256$210000$Tc0ZY8+Senb7DWatg+zCtA==$RgXmPKelWY6lzf3W1zQ9eTdI4/wzn/GcJOW3P13SESI=','1111',12,2032,50000,1000,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (1,1,'Ada Okuma Lambası Haftası','PRODUCT',1,'PERCENTAGE',5,'2026-12-25 12:00:00','2027-01-01 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (1,6,NULL,'WALLET',NULL,'Wallet','PENDING',540,0,540,'c81fc43c-f778-448b-9b67-85ce926120c5','2026-12-17 12:00:00',NULL);
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (1,1,2,'Ada Okuma Lambası',1,450,450,20,90,540);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (6,'TOP_UP',1000,1000,1,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_order_id,description,created_at) VALUES (6,'ORDER_PAYMENT',-540,460,1,'Sipariş 1','2026-12-17 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (1,'HX-2026-00001','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00001
Sipariş No: #1
Tarih: 2026-12-17 12:00:00
Müşteri: Ayşe Şen
Ödeme Yöntemi: Cüzdan
ÜRÜNLER
Ada Okuma Lambası (Satıcı: Ada Tasarım) x1
Birim: 450.00 TL | KDV %20: 90.00 TL
Ürün Toplamı (KDV Dahil): 540.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 540.00 TL','2026-12-17 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (6,'CHECKOUT','ORDER',1,'{"order": 1, "total": 540, "method": "WALLET", "invoice": "HX-2026-00001"}','2026-12-17 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (6,'PURCHASE_REWARD',1,'FIXED',25,'2026-12-17 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (6,2,1,'Ada Okuma Lambası için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (2,6,1,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (6,2,'Ada Okuma Lambası ilanının açıklamasını kontrol edebilir misiniz?','2026-12-19 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (6,'SEQUENCE_MEMORY','WIN',50,10,'2026-12-20 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (6,'EMAIL','cust.old@example.invalid','cust@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',1,'{"id": 1, "name": "Ada Okuma Lambası Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (7,9,2);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (2,7,'Can Kaya','VISA','card_pbkdf2_sha256$210000$Rt1fOe5Mnox8ZSFtF6Fp6A==$yJytaMfNMbmeX/aERUgi/TacGt9zXrIeJldgRIXfZ7U=','1111',12,2032,50000,5164,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (2,1,'Yel İkili Kanepe Haftası','PRODUCT',8,'PERCENTAGE',10,'2027-01-01 12:00:00','2027-01-08 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (2,7,4,'CREDIT_CARD',2,'VISA **** 1111','PREPARING',4164,0,4164,'fc9620e2-d514-477d-bb6b-27c20e7e6a90','2026-12-14 12:00:00',NULL);
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (2,8,5,'Yel İkili Kanepe',1,3470,3470,20,694,4164);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (7,'TOP_UP',1000,1000,2,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (2,'HX-2026-00002','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00002
Sipariş No: #2
Tarih: 2026-12-14 12:00:00
Müşteri: Can Kaya
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Yel İkili Kanepe (Satıcı: Kuzey Atölye) x1
Birim: 3470.00 TL | KDV %20: 694.00 TL
Ürün Toplamı (KDV Dahil): 4164.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 4164.00 TL','2026-12-14 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (7,'CHECKOUT','ORDER',2,'{"order": 2, "total": 4164, "method": "CREDIT_CARD", "invoice": "HX-2026-00002"}','2026-12-14 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (7,'PURCHASE_REWARD',2,'PERCENTAGE',10,'2026-12-14 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (7,5,8,'Yel İkili Kanepe için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (5,7,8,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (7,5,'Yel İkili Kanepe ilanının açıklamasını kontrol edebilir misiniz?','2026-12-18 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (7,'WEIGHTED_TERRITORY','WIN',51,15,'2026-12-19 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (7,'EMAIL','buyer02.old@example.invalid','buyer02@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',2,'{"id": 2, "name": "Yel İkili Kanepe Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (8,16,1);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (3,8,'Elif Tuna','VISA','card_pbkdf2_sha256$210000$JeyH/wO4mIq3fA+wwHdhUA==$Zqt5wwA1HRTNV8soxHrWNRg+pVwmapm+x6WDJVJLusg=','1111',12,2032,50000,2092,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (3,1,'İnci Yan Sehpa Haftası','PRODUCT',15,'PERCENTAGE',15,'2027-01-08 12:00:00','2027-01-15 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (3,8,3,'CREDIT_CARD',3,'VISA **** 1111','ON_THE_WAY',1092,0,1092,'c341ebcd-92d9-4312-9c16-38067cb9da32','2026-12-11 12:00:00',NULL);
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (3,15,2,'İnci Yan Sehpa',1,910,910,20,182,1092);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (8,'TOP_UP',1000,1000,3,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (3,'HX-2026-00003','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00003
Sipariş No: #3
Tarih: 2026-12-11 12:00:00
Müşteri: Elif Tuna
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
İnci Yan Sehpa (Satıcı: Ada Tasarım) x1
Birim: 910.00 TL | KDV %20: 182.00 TL
Ürün Toplamı (KDV Dahil): 1092.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 1092.00 TL','2026-12-11 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (8,'CHECKOUT','ORDER',3,'{"order": 3, "total": 1092, "method": "CREDIT_CARD", "invoice": "HX-2026-00003"}','2026-12-11 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (8,'PURCHASE_REWARD',3,'FIXED',25,'2026-12-11 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (8,2,15,'İnci Yan Sehpa için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (2,8,15,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (8,2,'İnci Yan Sehpa ilanının açıklamasını kontrol edebilir misiniz?','2026-12-17 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (8,'SEQUENCE_MEMORY','WIN',52,20,'2026-12-18 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (8,'EMAIL','buyer03.old@example.invalid','buyer03@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',3,'{"id": 3, "name": "İnci Yan Sehpa Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (9,23,2);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (4,9,'Oğuz Aydın','VISA','card_pbkdf2_sha256$210000$X/OfSAN5Anb3qIwLXiGFCw==$/H4GtrNWRaRh411+AhMr5AfAwm6cWEG8V6QVWKB0eYk=','1111',12,2032,50000,1000,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (4,1,'Kuzey Kalem Seti Haftası','PRODUCT',22,'PERCENTAGE',5,'2027-01-15 12:00:00','2027-01-22 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (4,9,4,'WALLET',NULL,'Wallet','DELIVERED',84,20,104,'354367f7-0fcc-40df-b52a-3850e763190e','2026-12-08 12:00:00','2026-12-10 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (4,22,5,'Kuzey Kalem Seti',1,70,70,20,14,84);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (9,'TOP_UP',1000,1000,4,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_order_id,description,created_at) VALUES (9,'ORDER_PAYMENT',-104,896,4,'Sipariş 4','2026-12-08 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (4,'HX-2026-00004','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00004
Sipariş No: #4
Tarih: 2026-12-08 12:00:00
Müşteri: Oğuz Aydın
Ödeme Yöntemi: Cüzdan
ÜRÜNLER
Kuzey Kalem Seti (Satıcı: Kuzey Atölye) x1
Birim: 70.00 TL | KDV %20: 14.00 TL
Ürün Toplamı (KDV Dahil): 84.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 20.00 TL
GENEL TOPLAM: 104.00 TL','2026-12-08 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (9,'CHECKOUT','ORDER',4,'{"order": 4, "total": 104, "method": "WALLET", "invoice": "HX-2026-00004"}','2026-12-08 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (9,'PURCHASE_REWARD',4,'PERCENTAGE',10,'2026-12-08 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (9,22,3,'Kuzey Kalem Seti — Paketleme daha iyi olabilirdi.','2026-12-11 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (9,5,22,'Kuzey Kalem Seti için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (5,9,22,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (9,5,'Kuzey Kalem Seti ilanının açıklamasını kontrol edebilir misiniz?','2026-12-16 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (9,'WEIGHTED_TERRITORY','WIN',53,25,'2026-12-17 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (9,'EMAIL','buyer04.old@example.invalid','buyer04@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',4,'{"id": 4, "name": "Kuzey Kalem Seti Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (10,30,1);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (5,10,'Duru Yılmaz','VISA','card_pbkdf2_sha256$210000$3bT5y2fXKg7K/VRcitSgpQ==$ZOyCwkVRITb0JMEM7ZUoP5mqXXcelzCuBkcASx+iwTo=','1111',12,2032,50000,1186,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (5,1,'Güneş Masa Takvimi Haftası','PRODUCT',29,'PERCENTAGE',10,'2027-01-22 12:00:00','2027-01-29 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (5,10,3,'CREDIT_CARD',5,'VISA **** 1111','DELIVERED',186,0,186,'99d83849-a785-45e1-bf0e-2b426d3e198a','2026-12-05 12:00:00','2026-12-07 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (5,29,2,'Güneş Masa Takvimi',1,155,155,20,31,186);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (10,'TOP_UP',1000,1000,5,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (5,'HX-2026-00005','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00005
Sipariş No: #5
Tarih: 2026-12-05 12:00:00
Müşteri: Duru Yılmaz
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Güneş Masa Takvimi (Satıcı: Ada Tasarım) x1
Birim: 155.00 TL | KDV %20: 31.00 TL
Ürün Toplamı (KDV Dahil): 186.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 186.00 TL','2026-12-05 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (10,'CHECKOUT','ORDER',5,'{"order": 5, "total": 186, "method": "CREDIT_CARD", "invoice": "HX-2026-00005"}','2026-12-05 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (10,'PURCHASE_REWARD',5,'FIXED',25,'2026-12-05 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (10,29,4,'Güneş Masa Takvimi — Rengi görseldeki gibi.','2026-12-08 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (10,2,29,'Güneş Masa Takvimi için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (2,10,29,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (10,2,'Güneş Masa Takvimi ilanının açıklamasını kontrol edebilir misiniz?','2026-12-15 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (10,'SEQUENCE_MEMORY','WIN',54,30,'2026-12-16 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (10,'EMAIL','buyer05.old@example.invalid','buyer05@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',5,'{"id": 5, "name": "Güneş Masa Takvimi Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (11,37,2);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (6,11,'Efe Polat','VISA','card_pbkdf2_sha256$210000$qIeRhdUd9A9GR49m5+mK+w==$BpKjUlhxbtyr+1NlmjbJd1Qg8R16VC8ruIdzSo6CANQ=','1111',12,2032,50000,2140,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (6,1,'Ada Kulaklık Haftası','PRODUCT',36,'PERCENTAGE',15,'2027-01-29 12:00:00','2027-02-05 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (6,11,4,'CREDIT_CARD',6,'VISA **** 1111','DELIVERED',1140,0,1140,'09e72468-2799-4e36-be46-74e518031496','2026-12-02 12:00:00','2026-12-04 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (6,36,5,'Ada Kulaklık',1,950,950,20,190,1140);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (11,'TOP_UP',1000,1000,6,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (6,'HX-2026-00006','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00006
Sipariş No: #6
Tarih: 2026-12-02 12:00:00
Müşteri: Efe Polat
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Ada Kulaklık (Satıcı: Kuzey Atölye) x1
Birim: 950.00 TL | KDV %20: 190.00 TL
Ürün Toplamı (KDV Dahil): 1140.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 1140.00 TL','2026-12-02 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (11,'CHECKOUT','ORDER',6,'{"order": 6, "total": 1140, "method": "CREDIT_CARD", "invoice": "HX-2026-00006"}','2026-12-02 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (11,'PURCHASE_REWARD',6,'PERCENTAGE',10,'2026-12-02 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (11,36,5,'Ada Kulaklık — Özenli paketlenmiş, teşekkürler.','2026-12-05 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (11,5,36,'Ada Kulaklık için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (5,11,36,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (11,5,'Ada Kulaklık ilanının açıklamasını kontrol edebilir misiniz?','2026-12-14 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (11,'WEIGHTED_TERRITORY','WIN',55,35,'2026-12-15 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (11,'EMAIL','buyer06.old@example.invalid','buyer06@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',6,'{"id": 6, "name": "Ada Kulaklık Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (12,44,1);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (7,12,'Nil Öz','VISA','card_pbkdf2_sha256$210000$wRfMeNBfMBYzrL6Mz9BSgg==$uA6fjFsbyE1ao4JnXrdUsWuWW0FCYLZd2tKF0GVOhhA=','1111',12,2032,50000,1000,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (7,1,'Yel Bluetooth Hoparlör Haftası','PRODUCT',43,'PERCENTAGE',5,'2027-02-05 12:00:00','2027-02-12 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (7,12,3,'WALLET',NULL,'Wallet','DELIVERED',804,0,804,'35e700c2-ed18-4001-8911-1110a3d5afda','2026-11-29 12:00:00','2026-12-01 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (7,43,2,'Yel Bluetooth Hoparlör',1,670,670,20,134,804);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (12,'TOP_UP',1000,1000,7,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_order_id,description,created_at) VALUES (12,'ORDER_PAYMENT',-804,196,7,'Sipariş 7','2026-11-29 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (7,'HX-2026-00007','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00007
Sipariş No: #7
Tarih: 2026-11-29 12:00:00
Müşteri: Nil Öz
Ödeme Yöntemi: Cüzdan
ÜRÜNLER
Yel Bluetooth Hoparlör (Satıcı: Ada Tasarım) x1
Birim: 670.00 TL | KDV %20: 134.00 TL
Ürün Toplamı (KDV Dahil): 804.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 804.00 TL','2026-11-29 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (12,'CHECKOUT','ORDER',7,'{"order": 7, "total": 804, "method": "WALLET", "invoice": "HX-2026-00007"}','2026-11-29 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (12,'PURCHASE_REWARD',7,'FIXED',25,'2026-11-29 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (12,43,3,'Yel Bluetooth Hoparlör — Paketleme daha iyi olabilirdi.','2026-12-02 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (12,2,43,'Yel Bluetooth Hoparlör için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (2,12,43,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (12,2,'Yel Bluetooth Hoparlör ilanının açıklamasını kontrol edebilir misiniz?','2026-12-13 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (12,'SEQUENCE_MEMORY','WIN',56,10,'2026-12-14 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (12,'EMAIL','buyer07.old@example.invalid','buyer07@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',7,'{"id": 7, "name": "Yel Bluetooth Hoparlör Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (13,6,2);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (8,13,'Ezgi Işık','VISA','card_pbkdf2_sha256$210000$Y0n0Aq+oqZQbGdJDcsyLCA==$kN7AJAAsd9+k7EHK+d2cIIu8hd0WyTzX6RY/wazqE9c=','1111',12,2032,50000,1588,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (8,1,'İnci Okuma Lambası Haftası','PRODUCT',5,'PERCENTAGE',10,'2027-02-12 12:00:00','2027-02-19 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (8,13,4,'CREDIT_CARD',8,'VISA **** 1111','DELIVERED',588,0,588,'eea5901f-40a0-427d-bb0f-7adf6af58652','2026-11-26 12:00:00','2026-11-28 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (8,5,2,'İnci Okuma Lambası',1,490,490,20,98,588);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (13,'TOP_UP',1000,1000,8,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (8,'HX-2026-00008','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00008
Sipariş No: #8
Tarih: 2026-11-26 12:00:00
Müşteri: Ezgi Işık
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
İnci Okuma Lambası (Satıcı: Ada Tasarım) x1
Birim: 490.00 TL | KDV %20: 98.00 TL
Ürün Toplamı (KDV Dahil): 588.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 588.00 TL','2026-11-26 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (13,'CHECKOUT','ORDER',8,'{"order": 8, "total": 588, "method": "CREDIT_CARD", "invoice": "HX-2026-00008"}','2026-11-26 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (13,'PURCHASE_REWARD',8,'PERCENTAGE',10,'2026-11-26 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (13,5,4,'İnci Okuma Lambası — Rengi görseldeki gibi.','2026-11-29 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (13,2,5,'İnci Okuma Lambası için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (2,13,5,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (13,2,'İnci Okuma Lambası ilanının açıklamasını kontrol edebilir misiniz?','2026-12-12 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (13,'WEIGHTED_TERRITORY','WIN',57,15,'2026-12-13 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (13,'EMAIL','buyer08.old@example.invalid','buyer08@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',8,'{"id": 8, "name": "İnci Okuma Lambası Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (14,13,1);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (9,14,'Işıl Ünal','VISA','card_pbkdf2_sha256$210000$litA55up0mlbGfGkjX3UHQ==$C6YvSbvFFDUVjRjARu9Spi4d0hkO94bFK/HFaiH/ZRI=','1111',12,2032,50000,2056,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (9,1,'Kuzey Yan Sehpa Haftası','PRODUCT',12,'PERCENTAGE',15,'2027-02-19 12:00:00','2027-02-26 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (9,14,3,'CREDIT_CARD',9,'VISA **** 1111','DELIVERED',1056,0,1056,'398367ff-f2b2-44bd-ad68-0fd8b3d113e8','2026-11-23 12:00:00','2026-11-25 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (9,12,5,'Kuzey Yan Sehpa',1,880,880,20,176,1056);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (14,'TOP_UP',1000,1000,9,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (9,'HX-2026-00009','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00009
Sipariş No: #9
Tarih: 2026-11-23 12:00:00
Müşteri: Işıl Ünal
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Kuzey Yan Sehpa (Satıcı: Kuzey Atölye) x1
Birim: 880.00 TL | KDV %20: 176.00 TL
Ürün Toplamı (KDV Dahil): 1056.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 1056.00 TL','2026-11-23 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (14,'CHECKOUT','ORDER',9,'{"order": 9, "total": 1056, "method": "CREDIT_CARD", "invoice": "HX-2026-00009"}','2026-11-23 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (14,'PURCHASE_REWARD',9,'FIXED',25,'2026-11-23 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (14,12,5,'Kuzey Yan Sehpa — Özenli paketlenmiş, teşekkürler.','2026-11-26 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (14,5,12,'Kuzey Yan Sehpa için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (5,14,12,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (14,5,'Kuzey Yan Sehpa ilanının açıklamasını kontrol edebilir misiniz?','2026-12-11 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (14,'SEQUENCE_MEMORY','WIN',58,20,'2026-12-12 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (14,'EMAIL','buyer09.old@example.invalid','buyer09@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',9,'{"id": 9, "name": "Kuzey Yan Sehpa Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (15,20,2);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (10,15,'Alp Çelik','VISA','card_pbkdf2_sha256$210000$7bzL6pwspKhGt3eO3WOacg==$9CoCv0SS4k19Nn+NBbaFH0J63oG1MAwJ4FJNSiDzp7k=','1111',12,2032,50000,1000,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (10,1,'Güneş Çizgili Defter Haftası','PRODUCT',19,'PERCENTAGE',5,'2027-02-26 12:00:00','2027-03-05 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (10,15,4,'WALLET',NULL,'Wallet','DELIVERED',144,20,164,'3668279d-db18-4b42-acd6-c5c305134239','2026-11-20 12:00:00','2026-11-22 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (10,19,2,'Güneş Çizgili Defter',1,120,120,20,24,144);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (15,'TOP_UP',1000,1000,10,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_order_id,description,created_at) VALUES (15,'ORDER_PAYMENT',-164,836,10,'Sipariş 10','2026-11-20 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (10,'HX-2026-00010','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00010
Sipariş No: #10
Tarih: 2026-11-20 12:00:00
Müşteri: Alp Çelik
Ödeme Yöntemi: Cüzdan
ÜRÜNLER
Güneş Çizgili Defter (Satıcı: Ada Tasarım) x1
Birim: 120.00 TL | KDV %20: 24.00 TL
Ürün Toplamı (KDV Dahil): 144.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 20.00 TL
GENEL TOPLAM: 164.00 TL','2026-11-20 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (15,'CHECKOUT','ORDER',10,'{"order": 10, "total": 164, "method": "WALLET", "invoice": "HX-2026-00010"}','2026-11-20 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (15,'PURCHASE_REWARD',10,'PERCENTAGE',10,'2026-11-20 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (15,19,3,'Güneş Çizgili Defter — Paketleme daha iyi olabilirdi.','2026-11-23 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (15,2,19,'Güneş Çizgili Defter için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (2,15,19,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (15,2,'Güneş Çizgili Defter ilanının açıklamasını kontrol edebilir misiniz?','2026-12-10 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (15,'WEIGHTED_TERRITORY','WIN',59,25,'2026-12-11 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (15,'EMAIL','buyer10.old@example.invalid','buyer10@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',10,'{"id": 10, "name": "Güneş Çizgili Defter Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (16,27,1);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (11,16,'Ece Yıldız','VISA','card_pbkdf2_sha256$210000$7465XHtfHuDNAYPqup5QRQ==$PCkcgq7KR9leD0pt9s5QcNzWV9lMbSB2h5AIpD99FZQ=','1111',12,2032,50000,1150,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (11,1,'Ada Masa Takvimi Haftası','PRODUCT',26,'PERCENTAGE',10,'2027-03-05 12:00:00','2027-03-12 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (11,16,3,'CREDIT_CARD',11,'VISA **** 1111','DELIVERED',150,0,150,'85b59b0b-0adb-4e12-ba21-76346955c56a','2026-11-17 12:00:00','2026-11-19 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (11,26,5,'Ada Masa Takvimi',1,125,125,20,25,150);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (16,'TOP_UP',1000,1000,11,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (11,'HX-2026-00011','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00011
Sipariş No: #11
Tarih: 2026-11-17 12:00:00
Müşteri: Ece Yıldız
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Ada Masa Takvimi (Satıcı: Kuzey Atölye) x1
Birim: 125.00 TL | KDV %20: 25.00 TL
Ürün Toplamı (KDV Dahil): 150.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 150.00 TL','2026-11-17 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (16,'CHECKOUT','ORDER',11,'{"order": 11, "total": 150, "method": "CREDIT_CARD", "invoice": "HX-2026-00011"}','2026-11-17 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (16,'PURCHASE_REWARD',11,'FIXED',25,'2026-11-17 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (16,26,4,'Ada Masa Takvimi — Rengi görseldeki gibi.','2026-11-20 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (16,5,26,'Ada Masa Takvimi için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (5,16,26,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (16,5,'Ada Masa Takvimi ilanının açıklamasını kontrol edebilir misiniz?','2026-12-09 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (16,'SEQUENCE_MEMORY','WIN',60,30,'2026-12-10 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (16,'EMAIL','buyer11.old@example.invalid','buyer11@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',11,'{"id": 11, "name": "Ada Masa Takvimi Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (17,34,2);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (12,17,'Arda Öztürk','VISA','card_pbkdf2_sha256$210000$qoYPj3eoOG0spfd1HgwK+Q==$AyqYEQfSsBO238vcLQ6vojOlNUpq8Z9AmVG83Zf2l48=','1111',12,2032,50000,15904,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (12,1,'Yel Laptop Haftası','PRODUCT',33,'PERCENTAGE',15,'2027-03-12 12:00:00','2027-03-19 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (12,17,4,'CREDIT_CARD',12,'VISA **** 1111','DELIVERED',14904,0,14904,'c55dd330-f059-4191-a8f6-8e4d455ba365','2026-11-14 12:00:00','2026-11-16 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (12,33,2,'Yel Laptop',1,12420,12420,20,2484,14904);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (17,'TOP_UP',1000,1000,12,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (12,'HX-2026-00012','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00012
Sipariş No: #12
Tarih: 2026-11-14 12:00:00
Müşteri: Arda Öztürk
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Yel Laptop (Satıcı: Ada Tasarım) x1
Birim: 12420.00 TL | KDV %20: 2484.00 TL
Ürün Toplamı (KDV Dahil): 14904.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 14904.00 TL','2026-11-14 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (17,'CHECKOUT','ORDER',12,'{"order": 12, "total": 14904, "method": "CREDIT_CARD", "invoice": "HX-2026-00012"}','2026-11-14 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (17,'PURCHASE_REWARD',12,'PERCENTAGE',10,'2026-11-14 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (17,33,5,'Yel Laptop — Özenli paketlenmiş, teşekkürler.','2026-11-17 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (17,2,33,'Yel Laptop için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (2,17,33,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (17,2,'Yel Laptop ilanının açıklamasını kontrol edebilir misiniz?','2026-12-08 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (17,'WEIGHTED_TERRITORY','WIN',61,35,'2026-12-09 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (17,'EMAIL','buyer12.old@example.invalid','buyer12@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',12,'{"id": 12, "name": "Yel Laptop Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (18,41,1);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (13,18,'Ekin Demir','VISA','card_pbkdf2_sha256$210000$jDX1Da3oTHxxT+7kPTLkPA==$LVgNXEcp5jeyyCuorxUZgkJovPpLIsKDUdJBreV88BA=','1111',12,2032,50000,2188,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (13,1,'İnci Kulaklık Haftası','PRODUCT',40,'PERCENTAGE',5,'2027-03-19 12:00:00','2027-03-26 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (13,18,3,'CREDIT_CARD',13,'VISA **** 1111','DELIVERED',1188,0,1188,'cca939b3-d547-4824-9a6d-22fac4cc8556','2026-11-11 12:00:00','2026-11-13 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (13,40,5,'İnci Kulaklık',1,990,990,20,198,1188);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (18,'TOP_UP',1000,1000,13,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (13,'HX-2026-00013','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00013
Sipariş No: #13
Tarih: 2026-11-11 12:00:00
Müşteri: Ekin Demir
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
İnci Kulaklık (Satıcı: Kuzey Atölye) x1
Birim: 990.00 TL | KDV %20: 198.00 TL
Ürün Toplamı (KDV Dahil): 1188.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 1188.00 TL','2026-11-11 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (18,'CHECKOUT','ORDER',13,'{"order": 13, "total": 1188, "method": "CREDIT_CARD", "invoice": "HX-2026-00013"}','2026-11-11 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (18,'PURCHASE_REWARD',13,'FIXED',25,'2026-11-11 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (18,40,3,'İnci Kulaklık — Paketleme daha iyi olabilirdi.','2026-11-14 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (18,5,40,'İnci Kulaklık için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (5,18,40,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (18,5,'İnci Kulaklık ilanının açıklamasını kontrol edebilir misiniz?','2026-12-07 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (18,'SEQUENCE_MEMORY','WIN',62,10,'2026-12-08 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (18,'EMAIL','buyer13.old@example.invalid','buyer13@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',13,'{"id": 13, "name": "İnci Kulaklık Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (19,3,2);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (14,19,'Sarp Kılıç','VISA','card_pbkdf2_sha256$210000$IiIgC2dNezzEMjcnS3ulFQ==$gKvBztEGw6tTNq3QCLZeJTpZJHETnFLA0MAiB3T4WLs=','1111',12,2032,50000,1552,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (14,1,'Kuzey Okuma Lambası Haftası','PRODUCT',2,'PERCENTAGE',10,'2027-03-26 12:00:00','2027-04-02 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (14,19,4,'CREDIT_CARD',14,'VISA **** 1111','DELIVERED',552,0,552,'05dcd952-ff6f-4e82-9572-756e2aa23828','2026-11-08 12:00:00','2026-11-10 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (14,2,5,'Kuzey Okuma Lambası',1,460,460,20,92,552);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (19,'TOP_UP',1000,1000,14,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (14,'HX-2026-00014','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00014
Sipariş No: #14
Tarih: 2026-11-08 12:00:00
Müşteri: Sarp Kılıç
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Kuzey Okuma Lambası (Satıcı: Kuzey Atölye) x1
Birim: 460.00 TL | KDV %20: 92.00 TL
Ürün Toplamı (KDV Dahil): 552.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 552.00 TL','2026-11-08 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (19,'CHECKOUT','ORDER',14,'{"order": 14, "total": 552, "method": "CREDIT_CARD", "invoice": "HX-2026-00014"}','2026-11-08 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (19,'PURCHASE_REWARD',14,'PERCENTAGE',10,'2026-11-08 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (19,2,4,'Kuzey Okuma Lambası — Rengi görseldeki gibi.','2026-11-11 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (19,5,2,'Kuzey Okuma Lambası için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (5,19,2,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (19,5,'Kuzey Okuma Lambası ilanının açıklamasını kontrol edebilir misiniz?','2026-12-06 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (19,'WEIGHTED_TERRITORY','WIN',63,15,'2026-12-07 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (19,'EMAIL','buyer14.old@example.invalid','buyer14@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',14,'{"id": 14, "name": "Kuzey Okuma Lambası Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (20,10,1);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (15,20,'Defne Şen','VISA','card_pbkdf2_sha256$210000$fORJMQdo/B7UfUK9iog9uw==$OGmELheMP0wDI5NgaefDUFzQny7U6+tL6ejFjERPnck=','1111',12,2032,50000,5176,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (15,1,'Güneş İkili Kanepe Haftası','PRODUCT',9,'PERCENTAGE',15,'2027-04-02 12:00:00','2027-04-09 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (15,20,3,'CREDIT_CARD',15,'VISA **** 1111','DELIVERED',4176,0,4176,'1e677675-103d-41c1-a52f-85a3316d9f12','2026-11-05 12:00:00','2026-11-07 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (15,9,2,'Güneş İkili Kanepe',1,3480,3480,20,696,4176);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (20,'TOP_UP',1000,1000,15,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (15,'HX-2026-00015','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00015
Sipariş No: #15
Tarih: 2026-11-05 12:00:00
Müşteri: Defne Şen
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Güneş İkili Kanepe (Satıcı: Ada Tasarım) x1
Birim: 3480.00 TL | KDV %20: 696.00 TL
Ürün Toplamı (KDV Dahil): 4176.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 4176.00 TL','2026-11-05 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (20,'CHECKOUT','ORDER',15,'{"order": 15, "total": 4176, "method": "CREDIT_CARD", "invoice": "HX-2026-00015"}','2026-11-05 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (20,'PURCHASE_REWARD',15,'FIXED',25,'2026-11-05 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (20,9,5,'Güneş İkili Kanepe — Özenli paketlenmiş, teşekkürler.','2026-11-08 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (20,2,9,'Güneş İkili Kanepe için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (2,20,9,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (20,2,'Güneş İkili Kanepe ilanının açıklamasını kontrol edebilir misiniz?','2026-12-05 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (20,'SEQUENCE_MEMORY','WIN',64,20,'2026-12-06 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (20,'EMAIL','buyer15.old@example.invalid','buyer15@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',15,'{"id": 15, "name": "Güneş İkili Kanepe Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (21,17,2);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (16,21,'Ayşe Kaya','VISA','card_pbkdf2_sha256$210000$nIIObq4h1ZNqTixZDno3Bg==$RYTdInBAGyn8J8tQ2ebPAE7ErRTtbp5N9j4SaIxZ4/M=','1111',12,2032,50000,1000,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (16,1,'Ada Çizgili Defter Haftası','PRODUCT',16,'PERCENTAGE',5,'2027-04-09 12:00:00','2027-04-16 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (16,21,4,'WALLET',NULL,'Wallet','DELIVERED',108,20,128,'a5603270-6be7-4b4e-b5e7-84ba653aa693','2026-11-02 12:00:00','2026-11-04 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (16,16,5,'Ada Çizgili Defter',1,90,90,20,18,108);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (21,'TOP_UP',1000,1000,16,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_order_id,description,created_at) VALUES (21,'ORDER_PAYMENT',-128,872,16,'Sipariş 16','2026-11-02 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (16,'HX-2026-00016','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00016
Sipariş No: #16
Tarih: 2026-11-02 12:00:00
Müşteri: Ayşe Kaya
Ödeme Yöntemi: Cüzdan
ÜRÜNLER
Ada Çizgili Defter (Satıcı: Kuzey Atölye) x1
Birim: 90.00 TL | KDV %20: 18.00 TL
Ürün Toplamı (KDV Dahil): 108.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 20.00 TL
GENEL TOPLAM: 128.00 TL','2026-11-02 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (21,'CHECKOUT','ORDER',16,'{"order": 16, "total": 128, "method": "WALLET", "invoice": "HX-2026-00016"}','2026-11-02 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (21,'PURCHASE_REWARD',16,'PERCENTAGE',10,'2026-11-02 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (21,16,3,'Ada Çizgili Defter — Paketleme daha iyi olabilirdi.','2026-11-05 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (21,5,16,'Ada Çizgili Defter için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (5,21,16,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (21,5,'Ada Çizgili Defter ilanının açıklamasını kontrol edebilir misiniz?','2026-12-04 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (21,'WEIGHTED_TERRITORY','WIN',65,25,'2026-12-05 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (21,'EMAIL','buyer16.old@example.invalid','buyer16@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',16,'{"id": 16, "name": "Ada Çizgili Defter Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (22,24,1);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (17,22,'Can Tuna','VISA','card_pbkdf2_sha256$210000$SChd8hpPIHnaccV1fqXWUw==$x/7hIDLobFGpjkMW5oFPj5+a45SwdXt2Mlouqm43T9I=','1111',12,2032,50000,1116,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (17,1,'Yel Kalem Seti Haftası','PRODUCT',23,'PERCENTAGE',10,'2027-04-16 12:00:00','2027-04-23 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (17,22,3,'CREDIT_CARD',17,'VISA **** 1111','DELIVERED',96,20,116,'746f226d-6101-4de5-9a0d-1a110d089d16','2026-10-30 12:00:00','2026-11-01 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (17,23,2,'Yel Kalem Seti',1,80,80,20,16,96);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (22,'TOP_UP',1000,1000,17,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (17,'HX-2026-00017','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00017
Sipariş No: #17
Tarih: 2026-10-30 12:00:00
Müşteri: Can Tuna
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Yel Kalem Seti (Satıcı: Ada Tasarım) x1
Birim: 80.00 TL | KDV %20: 16.00 TL
Ürün Toplamı (KDV Dahil): 96.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 20.00 TL
GENEL TOPLAM: 116.00 TL','2026-10-30 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (22,'CHECKOUT','ORDER',17,'{"order": 17, "total": 116, "method": "CREDIT_CARD", "invoice": "HX-2026-00017"}','2026-10-30 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (22,'PURCHASE_REWARD',17,'FIXED',25,'2026-10-30 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (22,23,4,'Yel Kalem Seti — Rengi görseldeki gibi.','2026-11-02 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (22,2,23,'Yel Kalem Seti için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (2,22,23,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (22,2,'Yel Kalem Seti ilanının açıklamasını kontrol edebilir misiniz?','2026-12-03 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (22,'SEQUENCE_MEMORY','WIN',66,30,'2026-12-04 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (22,'EMAIL','buyer17.old@example.invalid','buyer17@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',17,'{"id": 17, "name": "Yel Kalem Seti Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (23,31,2);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (18,23,'Elif Aydın','VISA','card_pbkdf2_sha256$210000$eXHhTgqpWR05hGVMrdwtGw==$pnrcWqBKcN5pghPk8pE6ji6eYpYv6rexyJ0ay7ryqVI=','1111',12,2032,50000,1198,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (18,1,'İnci Masa Takvimi Haftası','PRODUCT',30,'PERCENTAGE',15,'2027-04-23 12:00:00','2027-04-30 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (18,23,4,'CREDIT_CARD',18,'VISA **** 1111','DELIVERED',198,0,198,'7cf972a3-b412-4cb0-b9be-da995ac4a780','2026-10-27 12:00:00','2026-10-29 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (18,30,5,'İnci Masa Takvimi',1,165,165,20,33,198);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (23,'TOP_UP',1000,1000,18,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (18,'HX-2026-00018','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00018
Sipariş No: #18
Tarih: 2026-10-27 12:00:00
Müşteri: Elif Aydın
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
İnci Masa Takvimi (Satıcı: Kuzey Atölye) x1
Birim: 165.00 TL | KDV %20: 33.00 TL
Ürün Toplamı (KDV Dahil): 198.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 198.00 TL','2026-10-27 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (23,'CHECKOUT','ORDER',18,'{"order": 18, "total": 198, "method": "CREDIT_CARD", "invoice": "HX-2026-00018"}','2026-10-27 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (23,'PURCHASE_REWARD',18,'PERCENTAGE',10,'2026-10-27 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (23,30,5,'İnci Masa Takvimi — Özenli paketlenmiş, teşekkürler.','2026-10-30 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (23,5,30,'İnci Masa Takvimi için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (5,23,30,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (23,5,'İnci Masa Takvimi ilanının açıklamasını kontrol edebilir misiniz?','2026-12-02 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (23,'WEIGHTED_TERRITORY','WIN',67,35,'2026-12-03 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (23,'EMAIL','buyer18.old@example.invalid','buyer18@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',18,'{"id": 18, "name": "İnci Masa Takvimi Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (24,38,1);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (19,24,'Oğuz Yılmaz','VISA','card_pbkdf2_sha256$210000$gjZkIEPLXEFrC1D8x8f6zg==$/55xKmFTvlBn/8ykz4DnVcpbN/vJlgk9Vb14VbuYGec=','1111',12,2032,50000,2152,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (19,1,'Kuzey Kulaklık Haftası','PRODUCT',37,'PERCENTAGE',5,'2027-04-30 12:00:00','2027-05-07 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (19,24,3,'CREDIT_CARD',19,'VISA **** 1111','DELIVERED',1152,0,1152,'adaca017-8146-4d09-a48c-ae4295721c4e','2026-10-24 12:00:00','2026-10-26 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (19,37,2,'Kuzey Kulaklık',1,960,960,20,192,1152);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (24,'TOP_UP',1000,1000,19,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (19,'HX-2026-00019','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00019
Sipariş No: #19
Tarih: 2026-10-24 12:00:00
Müşteri: Oğuz Yılmaz
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Kuzey Kulaklık (Satıcı: Ada Tasarım) x1
Birim: 960.00 TL | KDV %20: 192.00 TL
Ürün Toplamı (KDV Dahil): 1152.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 1152.00 TL','2026-10-24 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (24,'CHECKOUT','ORDER',19,'{"order": 19, "total": 1152, "method": "CREDIT_CARD", "invoice": "HX-2026-00019"}','2026-10-24 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (24,'PURCHASE_REWARD',19,'FIXED',25,'2026-10-24 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (24,37,3,'Kuzey Kulaklık — Paketleme daha iyi olabilirdi.','2026-10-27 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (24,2,37,'Kuzey Kulaklık için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (2,24,37,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (24,2,'Kuzey Kulaklık ilanının açıklamasını kontrol edebilir misiniz?','2026-12-01 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (24,'SEQUENCE_MEMORY','WIN',68,10,'2026-12-02 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (24,'EMAIL','buyer19.old@example.invalid','buyer19@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',19,'{"id": 19, "name": "Kuzey Kulaklık Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (25,1,2);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (20,25,'Duru Polat','VISA','card_pbkdf2_sha256$210000$4s9zj3IueLF5jvXUpnSPpA==$RRwmeEHCocMtG9wXtMYR7QBXCcdAYwIt3D29b7dtbI0=','1111',12,2032,50000,1816,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (20,1,'Güneş Bluetooth Hoparlör Haftası','PRODUCT',44,'PERCENTAGE',10,'2027-05-07 12:00:00','2027-05-14 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (20,25,4,'CREDIT_CARD',20,'VISA **** 1111','DELIVERED',816,0,816,'d8e4ab25-7324-4ac5-82e6-7d41b1561b6a','2026-10-21 12:00:00','2026-10-23 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (20,44,5,'Güneş Bluetooth Hoparlör',1,680,680,20,136,816);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (25,'TOP_UP',1000,1000,20,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (20,'HX-2026-00020','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00020
Sipariş No: #20
Tarih: 2026-10-21 12:00:00
Müşteri: Duru Polat
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Güneş Bluetooth Hoparlör (Satıcı: Kuzey Atölye) x1
Birim: 680.00 TL | KDV %20: 136.00 TL
Ürün Toplamı (KDV Dahil): 816.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 816.00 TL','2026-10-21 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (25,'CHECKOUT','ORDER',20,'{"order": 20, "total": 816, "method": "CREDIT_CARD", "invoice": "HX-2026-00020"}','2026-10-21 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (25,'PURCHASE_REWARD',20,'PERCENTAGE',10,'2026-10-21 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (25,44,4,'Güneş Bluetooth Hoparlör — Rengi görseldeki gibi.','2026-10-24 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (25,5,44,'Güneş Bluetooth Hoparlör için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (5,25,44,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (25,5,'Güneş Bluetooth Hoparlör ilanının açıklamasını kontrol edebilir misiniz?','2026-11-30 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (25,'WEIGHTED_TERRITORY','WIN',69,15,'2026-12-01 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (25,'EMAIL','buyer20.old@example.invalid','buyer20@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',20,'{"id": 20, "name": "Güneş Bluetooth Hoparlör Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (26,7,1);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (21,26,'Efe Öz','VISA','card_pbkdf2_sha256$210000$b1DCj2VF+qgXxS2YzkzfqQ==$5cZ74rvZ2h5YLda1ivNuzaIc5o/k3TYBiMkbyd4DqHg=','1111',12,2032,50000,5140,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (21,1,'Ada İkili Kanepe Haftası','PRODUCT',6,'PERCENTAGE',15,'2027-05-14 12:00:00','2027-05-21 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (21,26,3,'CREDIT_CARD',21,'VISA **** 1111','DELIVERED',4140,0,4140,'7a32e29a-424e-4290-b46e-75e5628a6f44','2026-10-18 12:00:00','2026-10-20 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (21,6,5,'Ada İkili Kanepe',1,3450,3450,20,690,4140);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (26,'TOP_UP',1000,1000,21,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (21,'HX-2026-00021','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00021
Sipariş No: #21
Tarih: 2026-10-18 12:00:00
Müşteri: Efe Öz
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Ada İkili Kanepe (Satıcı: Kuzey Atölye) x1
Birim: 3450.00 TL | KDV %20: 690.00 TL
Ürün Toplamı (KDV Dahil): 4140.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 4140.00 TL','2026-10-18 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (26,'CHECKOUT','ORDER',21,'{"order": 21, "total": 4140, "method": "CREDIT_CARD", "invoice": "HX-2026-00021"}','2026-10-18 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (26,'PURCHASE_REWARD',21,'FIXED',25,'2026-10-18 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (26,6,5,'Ada İkili Kanepe — Özenli paketlenmiş, teşekkürler.','2026-10-21 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (26,5,6,'Ada İkili Kanepe için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (5,26,6,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (26,5,'Ada İkili Kanepe ilanının açıklamasını kontrol edebilir misiniz?','2026-11-29 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (26,'SEQUENCE_MEMORY','WIN',70,20,'2026-11-30 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (26,'EMAIL','buyer21.old@example.invalid','buyer21@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',21,'{"id": 21, "name": "Ada İkili Kanepe Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (27,14,2);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (22,27,'Nil Işık','VISA','card_pbkdf2_sha256$210000$kYQhgo717qyPeT/d/MQrvw==$TXT9Z9XTsGUMyPQJgzkq+SZf2zySmrckBkZL/rkBn4A=','1111',12,2032,50000,2068,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (22,1,'Yel Yan Sehpa Haftası','PRODUCT',13,'PERCENTAGE',5,'2027-05-21 12:00:00','2027-05-28 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (22,27,4,'CREDIT_CARD',22,'VISA **** 1111','DELIVERED',1068,0,1068,'b9c1e98b-d083-4668-925c-bc1b32ec0c4e','2026-10-15 12:00:00','2026-10-17 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (22,13,2,'Yel Yan Sehpa',1,890,890,20,178,1068);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (27,'TOP_UP',1000,1000,22,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (22,'HX-2026-00022','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00022
Sipariş No: #22
Tarih: 2026-10-15 12:00:00
Müşteri: Nil Işık
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Yel Yan Sehpa (Satıcı: Ada Tasarım) x1
Birim: 890.00 TL | KDV %20: 178.00 TL
Ürün Toplamı (KDV Dahil): 1068.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 1068.00 TL','2026-10-15 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (27,'CHECKOUT','ORDER',22,'{"order": 22, "total": 1068, "method": "CREDIT_CARD", "invoice": "HX-2026-00022"}','2026-10-15 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (27,'PURCHASE_REWARD',22,'PERCENTAGE',10,'2026-10-15 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (27,13,3,'Yel Yan Sehpa — Paketleme daha iyi olabilirdi.','2026-10-18 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (27,2,13,'Yel Yan Sehpa için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (2,27,13,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (27,2,'Yel Yan Sehpa ilanının açıklamasını kontrol edebilir misiniz?','2026-11-28 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (27,'WEIGHTED_TERRITORY','WIN',71,25,'2026-11-29 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (27,'EMAIL','buyer22.old@example.invalid','buyer22@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',22,'{"id": 22, "name": "Yel Yan Sehpa Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (28,21,1);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (23,28,'Ezgi Ünal','VISA','card_pbkdf2_sha256$210000$SP57JL5ciBpHmWtcEAfhaw==$M6eHA0G2el6UsJ2HSqwT1dwRg2KsvRuH3AnMFtxSfYk=','1111',12,2032,50000,1156,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (23,1,'İnci Çizgili Defter Haftası','PRODUCT',20,'PERCENTAGE',10,'2027-05-28 12:00:00','2027-06-04 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (23,28,3,'CREDIT_CARD',23,'VISA **** 1111','DELIVERED',156,0,156,'4e9fc29f-6075-445d-b344-0a4d5204bdb7','2026-10-12 12:00:00','2026-10-14 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (23,20,5,'İnci Çizgili Defter',1,130,130,20,26,156);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (28,'TOP_UP',1000,1000,23,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (23,'HX-2026-00023','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00023
Sipariş No: #23
Tarih: 2026-10-12 12:00:00
Müşteri: Ezgi Ünal
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
İnci Çizgili Defter (Satıcı: Kuzey Atölye) x1
Birim: 130.00 TL | KDV %20: 26.00 TL
Ürün Toplamı (KDV Dahil): 156.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 156.00 TL','2026-10-12 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (28,'CHECKOUT','ORDER',23,'{"order": 23, "total": 156, "method": "CREDIT_CARD", "invoice": "HX-2026-00023"}','2026-10-12 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (28,'PURCHASE_REWARD',23,'FIXED',25,'2026-10-12 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (28,20,4,'İnci Çizgili Defter — Rengi görseldeki gibi.','2026-10-15 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (28,5,20,'İnci Çizgili Defter için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (5,28,20,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (28,5,'İnci Çizgili Defter ilanının açıklamasını kontrol edebilir misiniz?','2026-11-27 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (28,'SEQUENCE_MEMORY','WIN',72,30,'2026-11-28 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (28,'EMAIL','buyer23.old@example.invalid','buyer23@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',23,'{"id": 23, "name": "İnci Çizgili Defter Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (29,28,2);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (24,29,'Işıl Ateş','VISA','card_pbkdf2_sha256$210000$w20hID4A+t6OXVBtdCiw/A==$fxjEMfW1gxG1DeDcdmHiLZLRwTrh6Ypf9+p7Ub82Efs=','1111',12,2032,50000,1162,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (24,1,'Kuzey Masa Takvimi Haftası','PRODUCT',27,'PERCENTAGE',15,'2027-06-04 12:00:00','2027-06-11 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (24,29,4,'CREDIT_CARD',24,'VISA **** 1111','DELIVERED',162,0,162,'eb98e1e7-7657-432e-b236-101ac85eafa6','2026-10-09 12:00:00','2026-10-11 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (24,27,2,'Kuzey Masa Takvimi',1,135,135,20,27,162);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (29,'TOP_UP',1000,1000,24,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (24,'HX-2026-00024','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00024
Sipariş No: #24
Tarih: 2026-10-09 12:00:00
Müşteri: Işıl Ateş
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Kuzey Masa Takvimi (Satıcı: Ada Tasarım) x1
Birim: 135.00 TL | KDV %20: 27.00 TL
Ürün Toplamı (KDV Dahil): 162.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 162.00 TL','2026-10-09 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (29,'CHECKOUT','ORDER',24,'{"order": 24, "total": 162, "method": "CREDIT_CARD", "invoice": "HX-2026-00024"}','2026-10-09 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (29,'PURCHASE_REWARD',24,'PERCENTAGE',10,'2026-10-09 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (29,27,5,'Kuzey Masa Takvimi — Özenli paketlenmiş, teşekkürler.','2026-10-12 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (29,2,27,'Kuzey Masa Takvimi için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (2,29,27,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (29,2,'Kuzey Masa Takvimi ilanının açıklamasını kontrol edebilir misiniz?','2026-11-26 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (29,'WEIGHTED_TERRITORY','WIN',73,35,'2026-11-27 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (29,'EMAIL','buyer24.old@example.invalid','buyer24@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',24,'{"id": 24, "name": "Kuzey Masa Takvimi Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (30,35,1);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (25,30,'Alp Yıldız','VISA','card_pbkdf2_sha256$210000$p+UDrKrF6LtGBjlA2QhA4A==$PEjtg7iIKCIoWvQmFc6lfB/sfB9XhULHeqsuo6uJozM=','1111',12,2032,50000,15916,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (25,1,'Güneş Laptop Haftası','PRODUCT',34,'PERCENTAGE',5,'2027-06-11 12:00:00','2027-06-18 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (25,30,3,'CREDIT_CARD',25,'VISA **** 1111','DELIVERED',14916,0,14916,'ef2e70e4-f834-46c7-b50b-a0560047d8b5','2026-10-06 12:00:00','2026-10-08 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (25,34,5,'Güneş Laptop',1,12430,12430,20,2486,14916);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (30,'TOP_UP',1000,1000,25,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (25,'HX-2026-00025','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00025
Sipariş No: #25
Tarih: 2026-10-06 12:00:00
Müşteri: Alp Yıldız
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Güneş Laptop (Satıcı: Kuzey Atölye) x1
Birim: 12430.00 TL | KDV %20: 2486.00 TL
Ürün Toplamı (KDV Dahil): 14916.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 14916.00 TL','2026-10-06 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (30,'CHECKOUT','ORDER',25,'{"order": 25, "total": 14916, "method": "CREDIT_CARD", "invoice": "HX-2026-00025"}','2026-10-06 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (30,'PURCHASE_REWARD',25,'FIXED',25,'2026-10-06 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (30,34,3,'Güneş Laptop — Paketleme daha iyi olabilirdi.','2026-10-09 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (30,5,34,'Güneş Laptop için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (5,30,34,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (30,5,'Güneş Laptop ilanının açıklamasını kontrol edebilir misiniz?','2026-11-25 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (30,'SEQUENCE_MEMORY','WIN',74,10,'2026-11-26 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (30,'EMAIL','buyer25.old@example.invalid','buyer25@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',25,'{"id": 25, "name": "Güneş Laptop Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (31,42,2);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (26,31,'Ece Öztürk','VISA','card_pbkdf2_sha256$210000$oqcBU1aU2mq2hRrYlk6CzA==$j8BWJla5kl0KgzJP47Md2d9UdLRcevSRSe0uUFh6leQ=','1111',12,2032,50000,1780,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (26,1,'Ada Bluetooth Hoparlör Haftası','PRODUCT',41,'PERCENTAGE',10,'2027-06-18 12:00:00','2027-06-25 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (26,31,4,'CREDIT_CARD',26,'VISA **** 1111','DELIVERED',780,0,780,'ba7be750-073c-407e-8ecc-06ef3bef6856','2026-10-03 12:00:00','2026-10-05 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (26,41,2,'Ada Bluetooth Hoparlör',1,650,650,20,130,780);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (31,'TOP_UP',1000,1000,26,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (26,'HX-2026-00026','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00026
Sipariş No: #26
Tarih: 2026-10-03 12:00:00
Müşteri: Ece Öztürk
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Ada Bluetooth Hoparlör (Satıcı: Ada Tasarım) x1
Birim: 650.00 TL | KDV %20: 130.00 TL
Ürün Toplamı (KDV Dahil): 780.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 780.00 TL','2026-10-03 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (31,'CHECKOUT','ORDER',26,'{"order": 26, "total": 780, "method": "CREDIT_CARD", "invoice": "HX-2026-00026"}','2026-10-03 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (31,'PURCHASE_REWARD',26,'PERCENTAGE',10,'2026-10-03 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (31,41,4,'Ada Bluetooth Hoparlör — Rengi görseldeki gibi.','2026-10-06 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (31,2,41,'Ada Bluetooth Hoparlör için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (2,31,41,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (31,2,'Ada Bluetooth Hoparlör ilanının açıklamasını kontrol edebilir misiniz?','2026-11-24 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (31,'WEIGHTED_TERRITORY','WIN',75,15,'2026-11-25 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (31,'EMAIL','buyer26.old@example.invalid','buyer26@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',26,'{"id": 26, "name": "Ada Bluetooth Hoparlör Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (32,4,1);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (27,32,'Arda Demir','VISA','card_pbkdf2_sha256$210000$V5Uo1UTLZzCxXP326r2l3w==$YFsulGcTdW5kD/aYLH29OroKTLLbdfoc816IoujjdzY=','1111',12,2032,50000,1564,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (27,1,'Yel Okuma Lambası Haftası','PRODUCT',3,'PERCENTAGE',15,'2027-06-25 12:00:00','2027-07-02 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (27,32,3,'CREDIT_CARD',27,'VISA **** 1111','DELIVERED',564,0,564,'9c390a29-6ae2-4583-b562-237927b6cb19','2026-09-30 12:00:00','2026-10-02 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (27,3,2,'Yel Okuma Lambası',1,470,470,20,94,564);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (32,'TOP_UP',1000,1000,27,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (27,'HX-2026-00027','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00027
Sipariş No: #27
Tarih: 2026-09-30 12:00:00
Müşteri: Arda Demir
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Yel Okuma Lambası (Satıcı: Ada Tasarım) x1
Birim: 470.00 TL | KDV %20: 94.00 TL
Ürün Toplamı (KDV Dahil): 564.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 564.00 TL','2026-09-30 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (32,'CHECKOUT','ORDER',27,'{"order": 27, "total": 564, "method": "CREDIT_CARD", "invoice": "HX-2026-00027"}','2026-09-30 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (32,'PURCHASE_REWARD',27,'FIXED',25,'2026-09-30 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (32,3,5,'Yel Okuma Lambası — Özenli paketlenmiş, teşekkürler.','2026-10-03 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (32,2,3,'Yel Okuma Lambası için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (2,32,3,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (32,2,'Yel Okuma Lambası ilanının açıklamasını kontrol edebilir misiniz?','2026-11-23 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (32,'SEQUENCE_MEMORY','WIN',76,20,'2026-11-24 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (32,'EMAIL','buyer27.old@example.invalid','buyer27@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',27,'{"id": 27, "name": "Yel Okuma Lambası Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (33,11,2);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (28,33,'Ekin Kılıç','VISA','card_pbkdf2_sha256$210000$PLHvIfsBctMPbBfpgxymBQ==$gCfK5ZkfqUWc9cTr39b8h358skEDduzbpQXZI6bp0mA=','1111',12,2032,50000,5188,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (28,1,'İnci İkili Kanepe Haftası','PRODUCT',10,'PERCENTAGE',5,'2027-07-02 12:00:00','2027-07-09 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (28,33,4,'CREDIT_CARD',28,'VISA **** 1111','DELIVERED',4188,0,4188,'10962d51-e4ab-4ef0-8745-7cc053e910d5','2026-09-27 12:00:00','2026-09-29 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (28,10,5,'İnci İkili Kanepe',1,3490,3490,20,698,4188);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (33,'TOP_UP',1000,1000,28,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (28,'HX-2026-00028','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00028
Sipariş No: #28
Tarih: 2026-09-27 12:00:00
Müşteri: Ekin Kılıç
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
İnci İkili Kanepe (Satıcı: Kuzey Atölye) x1
Birim: 3490.00 TL | KDV %20: 698.00 TL
Ürün Toplamı (KDV Dahil): 4188.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 0.00 TL
GENEL TOPLAM: 4188.00 TL','2026-09-27 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (33,'CHECKOUT','ORDER',28,'{"order": 28, "total": 4188, "method": "CREDIT_CARD", "invoice": "HX-2026-00028"}','2026-09-27 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (33,'PURCHASE_REWARD',28,'PERCENTAGE',10,'2026-09-27 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (33,10,3,'İnci İkili Kanepe — Paketleme daha iyi olabilirdi.','2026-09-30 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (33,5,10,'İnci İkili Kanepe için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (5,33,10,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (33,5,'İnci İkili Kanepe ilanının açıklamasını kontrol edebilir misiniz?','2026-11-22 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (33,'WEIGHTED_TERRITORY','WIN',77,25,'2026-11-23 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (33,'EMAIL','buyer28.old@example.invalid','buyer28@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',28,'{"id": 28, "name": "İnci İkili Kanepe Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (34,18,1);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (29,34,'Sarp Şen','VISA','card_pbkdf2_sha256$210000$pxWWOzOMKeYWgjpu+B7GFg==$IQvv5pslX+EIrZ5WgNbS7aYDczux13fziK1Lkh7DMnE=','1111',12,2032,50000,1140,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (29,1,'Kuzey Çizgili Defter Haftası','PRODUCT',17,'PERCENTAGE',10,'2027-07-09 12:00:00','2027-07-16 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (29,34,3,'CREDIT_CARD',29,'VISA **** 1111','DELIVERED',120,20,140,'4cb76168-2c96-4474-b92c-f8474de9ee1f','2026-09-24 12:00:00','2026-09-26 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (29,17,2,'Kuzey Çizgili Defter',1,100,100,20,20,120);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (34,'TOP_UP',1000,1000,29,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (29,'HX-2026-00029','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00029
Sipariş No: #29
Tarih: 2026-09-24 12:00:00
Müşteri: Sarp Şen
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Kuzey Çizgili Defter (Satıcı: Ada Tasarım) x1
Birim: 100.00 TL | KDV %20: 20.00 TL
Ürün Toplamı (KDV Dahil): 120.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 20.00 TL
GENEL TOPLAM: 140.00 TL','2026-09-24 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (34,'CHECKOUT','ORDER',29,'{"order": 29, "total": 140, "method": "CREDIT_CARD", "invoice": "HX-2026-00029"}','2026-09-24 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (34,'PURCHASE_REWARD',29,'FIXED',25,'2026-09-24 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (34,17,4,'Kuzey Çizgili Defter — Rengi görseldeki gibi.','2026-09-27 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (34,2,17,'Kuzey Çizgili Defter için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (2,34,17,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (34,2,'Kuzey Çizgili Defter ilanının açıklamasını kontrol edebilir misiniz?','2026-11-21 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (34,'SEQUENCE_MEMORY','WIN',78,30,'2026-11-22 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (34,'EMAIL','buyer29.old@example.invalid','buyer29@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',29,'{"id": 29, "name": "Kuzey Çizgili Defter Haftası"}','2026-12-18 12:00:00');
INSERT INTO cart_items (user_id,product_id,quantity) VALUES (35,25,2);
INSERT INTO saved_cards (id,user_id,cardholder_name,card_brand,card_number_hash,last_four,expiry_month,expiry_year,credit_limit,used_amount,created_at) VALUES (30,35,'Defne Kaya','VISA','card_pbkdf2_sha256$210000$JOyiQtnQ+r39LJYW2wlH9g==$5Znpo5B0RMW9Af/a3LCeELdn3THU4CMHYeTKX9pWpR0=','1111',12,2032,50000,1128,'2026-07-28 12:00:00');
INSERT INTO campaigns (id,created_by_admin_id,name,target_type,target_product_id,discount_type,discount_value,starts_at,ends_at,created_at) VALUES (30,1,'Güneş Kalem Seti Haftası','PRODUCT',24,'PERCENTAGE',15,'2027-07-16 12:00:00','2027-07-23 12:00:00','2026-12-18 12:00:00');
INSERT INTO orders (id,customer_id,carrier_id,payment_method,saved_card_id,masked_payment_ref,status,items_total,shipping_fee,total,idempotency_key,created_at,delivered_at) VALUES (30,35,4,'CREDIT_CARD',30,'VISA **** 1111','DELIVERED',108,20,128,'32b20b79-22b5-4e14-8240-6fc04423e02a','2026-09-21 12:00:00','2026-09-23 12:00:00');
INSERT INTO order_items (order_id,product_id,seller_id,product_name,quantity,base_unit_price,effective_unit_price,vat_percent,vat_amount,line_total) VALUES (30,24,5,'Güneş Kalem Seti',1,90,90,20,18,108);
INSERT INTO wallet_transactions (user_id,tx_type,amount,balance_after,related_card_id,description,created_at) VALUES (35,'TOP_UP',1000,1000,30,'Demo wallet deposit','2026-08-12 12:00:00');
INSERT INTO invoices (order_id,invoice_number,snapshot_clob,issued_at) VALUES (30,'HX-2026-00030','HASEXPRESS E-TİCARET FATURASI
Fatura No: HX-2026-00030
Sipariş No: #30
Tarih: 2026-09-21 12:00:00
Müşteri: Defne Kaya
Ödeme Yöntemi: VISA **** 1111
ÜRÜNLER
Güneş Kalem Seti (Satıcı: Kuzey Atölye) x1
Birim: 90.00 TL | KDV %20: 18.00 TL
Ürün Toplamı (KDV Dahil): 108.00 TL
Kampanya / Sadakat / Kupon: 0.00 TL
Kargo Ücreti: 20.00 TL
GENEL TOPLAM: 128.00 TL','2026-09-21 12:00:00');
INSERT INTO transaction_logs (actor_user_id,event_type,entity_type,entity_id,payload_clob,created_at) VALUES (35,'CHECKOUT','ORDER',30,'{"order": 30, "total": 128, "method": "CREDIT_CARD", "invoice": "HX-2026-00030"}','2026-09-21 12:00:00');
INSERT INTO coupons (customer_id,source_type,earned_order_id,discount_type,discount_value,created_at) VALUES (35,'PURCHASE_REWARD',30,'PERCENTAGE',10,'2026-09-21 12:00:00');
INSERT INTO ratings (user_id,product_id,score,review_text,created_at) VALUES (35,24,5,'Güneş Kalem Seti — Özenli paketlenmiş, teşekkürler.','2026-09-24 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (35,5,24,'Güneş Kalem Seti için farklı renkler mevcut mu?','2026-08-22 12:00:00');
INSERT INTO messages (sender_id,recipient_id,product_id,body,sent_at) VALUES (5,35,24,'Merhaba, diğer renkleri mağaza sayfamızda bulabilirsiniz.','2026-08-23 12:00:00');
INSERT INTO user_reports (reporter_id,reported_user_id,reason,created_at) VALUES (35,5,'Güneş Kalem Seti ilanının açıklamasını kontrol edebilir misiniz?','2026-11-20 12:00:00');
INSERT INTO game_sessions (user_id,game_type,outcome,score,points_awarded,played_at) VALUES (35,'WEIGHTED_TERRITORY','WIN',79,35,'2026-11-21 12:00:00');
INSERT INTO profile_changes (user_id,field_name,old_value,new_value,changed_at) VALUES (35,'EMAIL','buyer30.old@example.invalid','buyer30@example.invalid','2026-08-02 12:00:00');
INSERT INTO admin_actions (admin_id,action_type,target_entity_id,after_snapshot,created_at) VALUES (1,'CREATE_CAMPAIGN',30,'{"id": 30, "name": "Güneş Kalem Seti Haftası"}','2026-12-18 12:00:00');
COMMIT;
