-- =====================================================================
-- Banco de Preços em Saúde (BPS) - DDL (MySQL 8.0.16+)
-- Esquema: bps_medicamentos
--
-- Gerado a partir do modelo relacional (mdr_pdm, MySQL Workbench), com
-- os nomes de restrição do dicionário de dados. Depois deste script,
-- rode o DML.sql para a carga de exemplo.
--
-- Diferenças em relação ao dicionário de dados:
--   * medicamento.ds_item: VARCHAR(600) em vez de 450, porque o CSV
--     do BPS 2026 tem descrições com até 540 caracteres.
--   * pdm.no_classe: VARCHAR(100) em vez de 60, porque o CSV tem nomes
--     de classe com até 80 caracteres.
--   * Restrições CHECK (ck_*) e índices de consulta (ix_*), que não
--     aparecem no dicionário.
-- =====================================================================

SET @OLD_UNIQUE_CHECKS=@@UNIQUE_CHECKS, UNIQUE_CHECKS=0;
SET @OLD_FOREIGN_KEY_CHECKS=@@FOREIGN_KEY_CHECKS, FOREIGN_KEY_CHECKS=0;
SET @OLD_SQL_MODE=@@SQL_MODE, SQL_MODE='ONLY_FULL_GROUP_BY,STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

-- -----------------------------------------------------
-- Schema bps_medicamentos
-- -----------------------------------------------------
DROP SCHEMA IF EXISTS `bps_medicamentos` ;

CREATE SCHEMA IF NOT EXISTS `bps_medicamentos` DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci ;
USE `bps_medicamentos` ;

-- -----------------------------------------------------
-- Table `bps_medicamentos`.`estado`
-- -----------------------------------------------------
DROP TABLE IF EXISTS `bps_medicamentos`.`estado` ;

CREATE TABLE IF NOT EXISTS `bps_medicamentos`.`estado` (
  `id_estado` INT NOT NULL AUTO_INCREMENT,
  `sg_uf` CHAR(2) NOT NULL,
  `no_estado` VARCHAR(30) NOT NULL,
  CONSTRAINT `pk_estado` PRIMARY KEY (`id_estado`),
  UNIQUE INDEX `uk_estado_sg_uf` (`sg_uf` ASC) VISIBLE,
  UNIQUE INDEX `uk_estado_no_estado` (`no_estado` ASC) VISIBLE,
  CONSTRAINT `ck_estado_sg_uf` CHECK (`sg_uf` REGEXP '^[A-Z]{2}$'))
ENGINE = InnoDB;


-- -----------------------------------------------------
-- Table `bps_medicamentos`.`municipio`
-- -----------------------------------------------------
DROP TABLE IF EXISTS `bps_medicamentos`.`municipio` ;

CREATE TABLE IF NOT EXISTS `bps_medicamentos`.`municipio` (
  `id_municipio` INT NOT NULL AUTO_INCREMENT,
  `co_ibge` INT NULL,
  `no_municipio` VARCHAR(60) NOT NULL,
  `id_estado` INT NOT NULL,
  CONSTRAINT `pk_municipio` PRIMARY KEY (`id_municipio`),
  UNIQUE INDEX `uk_municipio_co_ibge` (`co_ibge` ASC) VISIBLE,
  UNIQUE INDEX `uk_municipio_nome_estado` (`no_municipio` ASC, `id_estado` ASC) VISIBLE,
  INDEX `fk_municipio_estado_idx` (`id_estado` ASC) VISIBLE,
  CONSTRAINT `fk_municipio_estado`
    FOREIGN KEY (`id_estado`)
    REFERENCES `bps_medicamentos`.`estado` (`id_estado`)
    ON DELETE RESTRICT
    ON UPDATE CASCADE)
ENGINE = InnoDB;


-- -----------------------------------------------------
-- Table `bps_medicamentos`.`instituicao`
-- -----------------------------------------------------
DROP TABLE IF EXISTS `bps_medicamentos`.`instituicao` ;

CREATE TABLE IF NOT EXISTS `bps_medicamentos`.`instituicao` (
  `id_instituicao` INT NOT NULL AUTO_INCREMENT,
  `cnpj_instituicao` CHAR(14) NOT NULL,
  `no_instituicao` VARCHAR(150) NOT NULL,
  `ds_esfera` VARCHAR(20) NOT NULL,
  `id_municipio` INT NOT NULL,
  CONSTRAINT `pk_instituicao` PRIMARY KEY (`id_instituicao`),
  UNIQUE INDEX `uk_instituicao_cnpj` (`cnpj_instituicao` ASC) VISIBLE,
  INDEX `fk_instituicao_municipio_idx` (`id_municipio` ASC) VISIBLE,
  CONSTRAINT `ck_instituicao_cnpj` CHECK (`cnpj_instituicao` REGEXP '^[0-9]{14}$'),
  CONSTRAINT `fk_instituicao_municipio`
    FOREIGN KEY (`id_municipio`)
    REFERENCES `bps_medicamentos`.`municipio` (`id_municipio`)
    ON DELETE RESTRICT
    ON UPDATE CASCADE)
ENGINE = InnoDB;


-- -----------------------------------------------------
-- Table `bps_medicamentos`.`usuario`
-- -----------------------------------------------------
DROP TABLE IF EXISTS `bps_medicamentos`.`usuario` ;

CREATE TABLE IF NOT EXISTS `bps_medicamentos`.`usuario` (
  `id_usuario` INT NOT NULL AUTO_INCREMENT,
  `no_usuario` VARCHAR(150) NOT NULL,
  `ds_email` VARCHAR(150) NOT NULL,
  `ds_senha_hash` VARCHAR(255) NOT NULL,
  `tp_perfil` VARCHAR(20) NOT NULL,
  `fg_ativo` CHAR(1) NOT NULL DEFAULT 'S',
  `dt_cadastro` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `id_instituicao` INT NULL,
  CONSTRAINT `pk_usuario` PRIMARY KEY (`id_usuario`),
  UNIQUE INDEX `uk_usuario_email` (`ds_email` ASC) VISIBLE,
  INDEX `fk_usuario_instituicao_idx` (`id_instituicao` ASC) VISIBLE,
  CONSTRAINT `ck_usuario_perfil` CHECK (`tp_perfil` IN ('ADMIN', 'OPERADOR', 'CONSULTA')),
  CONSTRAINT `ck_usuario_ativo` CHECK (`fg_ativo` IN ('S', 'N')),
  CONSTRAINT `fk_usuario_instituicao`
    FOREIGN KEY (`id_instituicao`)
    REFERENCES `bps_medicamentos`.`instituicao` (`id_instituicao`)
    ON DELETE RESTRICT
    ON UPDATE CASCADE)
ENGINE = InnoDB;


-- -----------------------------------------------------
-- Table `bps_medicamentos`.`fabricante`
-- -----------------------------------------------------
DROP TABLE IF EXISTS `bps_medicamentos`.`fabricante` ;

CREATE TABLE IF NOT EXISTS `bps_medicamentos`.`fabricante` (
  `id_fabricante` INT NOT NULL AUTO_INCREMENT,
  `cnpj_fabricante` CHAR(14) NOT NULL,
  `no_fabricante` VARCHAR(150) NOT NULL,
  CONSTRAINT `pk_fabricante` PRIMARY KEY (`id_fabricante`),
  UNIQUE INDEX `uk_fabricante_cnpj` (`cnpj_fabricante` ASC) VISIBLE,
  CONSTRAINT `ck_fabricante_cnpj` CHECK (`cnpj_fabricante` REGEXP '^[0-9]{14}$'))
ENGINE = InnoDB;


-- -----------------------------------------------------
-- Table `bps_medicamentos`.`fornecedor`
-- -----------------------------------------------------
DROP TABLE IF EXISTS `bps_medicamentos`.`fornecedor` ;

CREATE TABLE IF NOT EXISTS `bps_medicamentos`.`fornecedor` (
  `id_fornecedor` INT NOT NULL AUTO_INCREMENT,
  `cnpj_fornecedor` CHAR(14) NOT NULL,
  `no_fornecedor` VARCHAR(150) NOT NULL,
  CONSTRAINT `pk_fornecedor` PRIMARY KEY (`id_fornecedor`),
  UNIQUE INDEX `uk_fornecedor_cnpj` (`cnpj_fornecedor` ASC) VISIBLE,
  CONSTRAINT `ck_fornecedor_cnpj` CHECK (`cnpj_fornecedor` REGEXP '^[0-9]{14}$'))
ENGINE = InnoDB;


-- -----------------------------------------------------
-- Table `bps_medicamentos`.`pdm`
-- -----------------------------------------------------
DROP TABLE IF EXISTS `bps_medicamentos`.`pdm` ;

CREATE TABLE IF NOT EXISTS `bps_medicamentos`.`pdm` (
  `id_pdm` INT NOT NULL AUTO_INCREMENT,
  `co_pdm` INT NOT NULL,
  `no_pdm` VARCHAR(60) NOT NULL,
  `co_classe` INT NOT NULL,
  `no_classe` VARCHAR(100) NOT NULL,
  CONSTRAINT `pk_pdm` PRIMARY KEY (`id_pdm`),
  UNIQUE INDEX `uk_pdm_co_pdm` (`co_pdm` ASC) VISIBLE)
ENGINE = InnoDB;


-- -----------------------------------------------------
-- Table `bps_medicamentos`.`medicamento`
-- -----------------------------------------------------
DROP TABLE IF EXISTS `bps_medicamentos`.`medicamento` ;

CREATE TABLE IF NOT EXISTS `bps_medicamentos`.`medicamento` (
  `id_medicamento` INT NOT NULL AUTO_INCREMENT,
  `co_catmat` INT NOT NULL,
  `ds_item` VARCHAR(600) NOT NULL,
  `id_pdm` INT NOT NULL,
  CONSTRAINT `pk_medicamento` PRIMARY KEY (`id_medicamento`),
  UNIQUE INDEX `uk_medicamento_co_catmat` (`co_catmat` ASC) VISIBLE,
  INDEX `fk_medicamento_pdm_idx` (`id_pdm` ASC) VISIBLE,
  CONSTRAINT `fk_medicamento_pdm`
    FOREIGN KEY (`id_pdm`)
    REFERENCES `bps_medicamentos`.`pdm` (`id_pdm`)
    ON DELETE RESTRICT
    ON UPDATE CASCADE)
ENGINE = InnoDB;


-- -----------------------------------------------------
-- Table `bps_medicamentos`.`processo_compra`
-- -----------------------------------------------------
DROP TABLE IF EXISTS `bps_medicamentos`.`processo_compra` ;

CREATE TABLE IF NOT EXISTS `bps_medicamentos`.`processo_compra` (
  `id_processo_compra` INT NOT NULL AUTO_INCREMENT,
  `id_instituicao` INT NOT NULL,
  `id_usuario_cadastro` INT NOT NULL,
  `nu_processo_compra` VARCHAR(30) NOT NULL,
  `nu_ata` VARCHAR(30) NULL,
  `ano_compra` SMALLINT NOT NULL,
  `dt_compra` DATE NOT NULL,
  `tp_compra` VARCHAR(20) NOT NULL,
  `modalidade` VARCHAR(40) NOT NULL,
  `validade_compra` SMALLINT NOT NULL,
  CONSTRAINT `pk_processo_compra` PRIMARY KEY (`id_processo_compra`),
  INDEX `ix_processo_compra_ano` (`ano_compra` ASC) VISIBLE,
  INDEX `ix_processo_compra_dt` (`dt_compra` ASC) VISIBLE,
  INDEX `ix_processo_compra_nu` (`id_instituicao` ASC, `nu_processo_compra` ASC, `ano_compra` ASC) VISIBLE,
  INDEX `fk_processo_compra_usuario_idx` (`id_usuario_cadastro` ASC) VISIBLE,
  CONSTRAINT `ck_processo_ano` CHECK (`ano_compra` BETWEEN 2000 AND 2100),
  CONSTRAINT `ck_processo_validade` CHECK (`validade_compra` > 0),
  CONSTRAINT `fk_processo_compra_instituicao`
    FOREIGN KEY (`id_instituicao`)
    REFERENCES `bps_medicamentos`.`instituicao` (`id_instituicao`)
    ON DELETE RESTRICT
    ON UPDATE CASCADE,
  CONSTRAINT `fk_processo_compra_usuario`
    FOREIGN KEY (`id_usuario_cadastro`)
    REFERENCES `bps_medicamentos`.`usuario` (`id_usuario`)
    ON DELETE RESTRICT
    ON UPDATE CASCADE)
ENGINE = InnoDB;


-- -----------------------------------------------------
-- Table `bps_medicamentos`.`item_compra`
-- -----------------------------------------------------
DROP TABLE IF EXISTS `bps_medicamentos`.`item_compra` ;

CREATE TABLE IF NOT EXISTS `bps_medicamentos`.`item_compra` (
  `id_item_compra` BIGINT NOT NULL AUTO_INCREMENT,
  `co_seq_bps` BIGINT NOT NULL,
  `id_processo_compra` INT NOT NULL,
  `id_medicamento` INT NOT NULL,
  `id_fornecedor` INT NOT NULL,
  `id_fabricante` INT NOT NULL,
  `id_usuario_insercao` INT NOT NULL,
  `dt_insercao` DATE NOT NULL,
  `fg_generico` CHAR(1) NULL,
  `registro_anvisa` VARCHAR(20) NULL,
  `un_fornecimento` VARCHAR(20) NULL,
  `un_medida_capacidade` VARCHAR(30) NULL,
  `sg_unidade_medida` VARCHAR(10) NULL,
  `vl_capacidade` DECIMAL(12,2) NULL,
  `qt_medicamento` INT NOT NULL,
  `vl_preco_unitario` DECIMAL(12,4) NOT NULL,
  `vl_preco_total` DECIMAL(16,2) NOT NULL,
  `ds_observacao` TEXT NULL,
  CONSTRAINT `pk_item_compra` PRIMARY KEY (`id_item_compra`),
  UNIQUE INDEX `uk_item_compra_co_seq_bps` (`co_seq_bps` ASC) VISIBLE,
  INDEX `fk_item_compra_processo_idx` (`id_processo_compra` ASC) VISIBLE,
  INDEX `fk_item_compra_medicamento_idx` (`id_medicamento` ASC) VISIBLE,
  INDEX `fk_item_compra_fornecedor_idx` (`id_fornecedor` ASC) VISIBLE,
  INDEX `fk_item_compra_fabricante_idx` (`id_fabricante` ASC) VISIBLE,
  INDEX `fk_item_compra_usuario_idx` (`id_usuario_insercao` ASC) VISIBLE,
  CONSTRAINT `ck_item_generico` CHECK (`fg_generico` IS NULL OR `fg_generico` IN ('S', 'N')),
  CONSTRAINT `ck_item_qt` CHECK (`qt_medicamento` > 0),
  CONSTRAINT `ck_item_preco` CHECK (`vl_preco_unitario` >= 0 AND `vl_preco_total` >= 0),
  CONSTRAINT `fk_item_compra_processo`
    FOREIGN KEY (`id_processo_compra`)
    REFERENCES `bps_medicamentos`.`processo_compra` (`id_processo_compra`)
    ON DELETE CASCADE
    ON UPDATE CASCADE,
  CONSTRAINT `fk_item_compra_medicamento`
    FOREIGN KEY (`id_medicamento`)
    REFERENCES `bps_medicamentos`.`medicamento` (`id_medicamento`)
    ON DELETE RESTRICT
    ON UPDATE CASCADE,
  CONSTRAINT `fk_item_compra_fornecedor`
    FOREIGN KEY (`id_fornecedor`)
    REFERENCES `bps_medicamentos`.`fornecedor` (`id_fornecedor`)
    ON DELETE RESTRICT
    ON UPDATE CASCADE,
  CONSTRAINT `fk_item_compra_fabricante`
    FOREIGN KEY (`id_fabricante`)
    REFERENCES `bps_medicamentos`.`fabricante` (`id_fabricante`)
    ON DELETE RESTRICT
    ON UPDATE CASCADE,
  CONSTRAINT `fk_item_compra_usuario`
    FOREIGN KEY (`id_usuario_insercao`)
    REFERENCES `bps_medicamentos`.`usuario` (`id_usuario`)
    ON DELETE RESTRICT
    ON UPDATE CASCADE)
ENGINE = InnoDB;


SET SQL_MODE=@OLD_SQL_MODE;
SET FOREIGN_KEY_CHECKS=@OLD_FOREIGN_KEY_CHECKS;
SET UNIQUE_CHECKS=@OLD_UNIQUE_CHECKS;
