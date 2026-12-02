-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- The resource creates these tables on its own when it starts. Run this only if your database user can't create tables.

CREATE TABLE IF NOT EXISTS `pixel_fuelco_stations` (
    `id` VARCHAR(48) NOT NULL,
    `owner` VARCHAR(64) NULL DEFAULT NULL,
    `owner_name` VARCHAR(96) NULL DEFAULT NULL,
    `balance` DECIMAL(14,2) NOT NULL DEFAULT 0,
    `stock_liters` DECIMAL(12,2) NOT NULL DEFAULT 0,
    `stock_cost_total` DECIMAL(14,2) NOT NULL DEFAULT 0,
    `price` DECIMAL(8,2) NOT NULL DEFAULT 0,
    `for_sale` TINYINT(1) NOT NULL DEFAULT 0,
    `sale_price` DECIMAL(14,2) NULL DEFAULT NULL,
    `paid_price` DECIMAL(14,2) NOT NULL DEFAULT 0,
    `purchased_at` DATETIME NULL DEFAULT NULL,
    `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    KEY `owner` (`owner`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `pixel_fuelco_staff` (
    `station_id` VARCHAR(48) NOT NULL,
    `citizenid` VARCHAR(64) NOT NULL,
    `name` VARCHAR(96) NOT NULL DEFAULT '',
    `role` VARCHAR(16) NOT NULL DEFAULT 'employee',
    `added_by` VARCHAR(64) NULL DEFAULT NULL,
    `added_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`station_id`, `citizenid`),
    KEY `citizenid` (`citizenid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `pixel_fuelco_orders` (
    `id` INT UNSIGNED NOT NULL AUTO_INCREMENT,
    `station_id` VARCHAR(48) NOT NULL,
    `owner` VARCHAR(64) NULL DEFAULT NULL,
    `liters` DECIMAL(12,2) NOT NULL,
    `unit_cost` DECIMAL(10,4) NOT NULL,
    `total_cost` DECIMAL(14,2) NOT NULL,
    `mode` VARCHAR(12) NOT NULL,
    -- unpaid, pending, awaiting, in_transit, delivered, cancelled, failed; due_at also holds a tanker run's claim expiry
    `status` VARCHAR(16) NOT NULL,
    `driver` VARCHAR(64) NULL DEFAULT NULL,
    `driver_name` VARCHAR(96) NULL DEFAULT NULL,
    `created_by` VARCHAR(64) NULL DEFAULT NULL,
    `created_at` INT UNSIGNED NOT NULL,
    `due_at` INT UNSIGNED NULL DEFAULT NULL,
    `updated_at` INT UNSIGNED NULL DEFAULT NULL,
    `refunded` DECIMAL(14,2) NOT NULL DEFAULT 0,
    PRIMARY KEY (`id`),
    KEY `station_status` (`station_id`, `status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `pixel_fuelco_promos` (
    `id` INT UNSIGNED NOT NULL AUTO_INCREMENT,
    `station_id` VARCHAR(48) NOT NULL,
    `owner` VARCHAR(64) NULL DEFAULT NULL,
    `name` VARCHAR(64) NOT NULL,
    `kind` VARCHAR(8) NOT NULL,
    `value` DECIMAL(8,2) NOT NULL,
    `starts_at` INT UNSIGNED NOT NULL,
    `ends_at` INT UNSIGNED NOT NULL,
    `max_uses` INT UNSIGNED NULL DEFAULT NULL,
    `uses` INT UNSIGNED NOT NULL DEFAULT 0,
    `status` VARCHAR(12) NOT NULL DEFAULT 'active',
    `created_by` VARCHAR(64) NULL DEFAULT NULL,
    `created_at` INT UNSIGNED NOT NULL,
    PRIMARY KEY (`id`),
    KEY `station_status` (`station_id`, `status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `pixel_fuelco_transactions` (
    `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `station_id` VARCHAR(48) NOT NULL,
    `owner` VARCHAR(64) NULL DEFAULT NULL,
    `type` VARCHAR(24) NOT NULL,
    `amount` DECIMAL(14,2) NOT NULL DEFAULT 0,
    `liters` DECIMAL(12,2) NOT NULL DEFAULT 0,
    `cogs` DECIMAL(14,2) NOT NULL DEFAULT 0,
    `actor` VARCHAR(64) NULL DEFAULT NULL,
    `actor_name` VARCHAR(96) NULL DEFAULT NULL,
    `note` VARCHAR(255) NULL DEFAULT NULL,
    `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    KEY `station_owner_type` (`station_id`, `owner`, `type`, `created_at`),
    KEY `station_owner_id` (`station_id`, `owner`, `id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- robbery cooldowns, kept across restarts (kind 'station' or 'player')
CREATE TABLE IF NOT EXISTS `pixel_fuelco_cooldowns` (
    `kind` VARCHAR(12) NOT NULL,
    `ckey` VARCHAR(64) NOT NULL,
    `until_at` INT UNSIGNED NOT NULL,
    PRIMARY KEY (`kind`, `ckey`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- one free tablet per character per station, so passing a station back and forth can't mint tablets
CREATE TABLE IF NOT EXISTS `pixel_fuelco_tablet_grants` (
    `citizenid` VARCHAR(64) NOT NULL,
    `station_id` VARCHAR(48) NOT NULL,
    `granted_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`citizenid`, `station_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `pixel_fuelco_sessions` (
    `id` VARCHAR(64) NOT NULL,
    `station_id` VARCHAR(48) NOT NULL,
    `owner` VARCHAR(64) NULL DEFAULT NULL,
    `citizenid` VARCHAR(64) NOT NULL,
    `status` VARCHAR(12) NOT NULL,
    `account` VARCHAR(16) NOT NULL,
    `liters_reserved` DECIMAL(10,2) NOT NULL,
    `liters_delivered` DECIMAL(10,2) NOT NULL DEFAULT 0,
    `reserved_cost` DECIMAL(14,2) NOT NULL DEFAULT 0,
    `unit_price` DECIMAL(8,2) NOT NULL,
    `base_price` DECIMAL(8,2) NOT NULL,
    `promo_id` INT UNSIGNED NULL DEFAULT NULL,
    `charged` DECIMAL(14,2) NOT NULL,
    `total` DECIMAL(14,2) NOT NULL DEFAULT 0,
    `refunded` DECIMAL(14,2) NOT NULL DEFAULT 0,
    `cogs` DECIMAL(14,2) NOT NULL DEFAULT 0,
    `reason` VARCHAR(24) NULL DEFAULT NULL,
    `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `finished_at` DATETIME NULL DEFAULT NULL,
    PRIMARY KEY (`id`),
    KEY `status` (`status`),
    KEY `citizen_station` (`citizenid`, `station_id`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `pixel_fuelco_payouts` (
    `id` INT UNSIGNED NOT NULL AUTO_INCREMENT,
    `citizenid` VARCHAR(64) NOT NULL,
    `account` VARCHAR(16) NOT NULL,
    `amount` DECIMAL(14,2) NOT NULL,
    `reason` VARCHAR(64) NOT NULL,
    `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `paid_at` DATETIME NULL DEFAULT NULL,
    PRIMARY KEY (`id`),
    KEY `citizen_unpaid` (`citizenid`, `paid_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `pixel_fuelco_upgrades` (
    `station_id` VARCHAR(48) NOT NULL,
    `track` VARCHAR(24) NOT NULL,
    `level` TINYINT UNSIGNED NOT NULL DEFAULT 0,
    `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`station_id`, `track`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
