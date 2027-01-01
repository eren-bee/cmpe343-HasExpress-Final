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
