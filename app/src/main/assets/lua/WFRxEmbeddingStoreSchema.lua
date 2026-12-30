--[[----------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2025 Adobe
All Rights Reserved.

NOTICE: All information contained herein is, and remains
the property of Adobe and its suppliers, if any. The intellectual
and technical concepts contained herein are proprietary to Adobe
and its suppliers and are protected by all applicable intellectual
property laws, including trade secret and copyright laws.
Dissemination of this information or reproduction of this material
is strictly forbidden unless prior written permission is obtained
from Adobe.

------------------------------------------------------------------------------]]

local WFArguments = require 'WFArguments'

--------------------------------------------------------------------------------

local check = assert( WFArguments.check )

--============================================================================--

-- @mark WFRxEmbeddingStoreSchema namespace

local WFRxEmbeddingStoreSchema = {}

--------------------------------------------------------------------------------

function WFRxEmbeddingStoreSchema.generateSchema( rxDatabase )

	check( 'WFRxDatabaseImp' )

	-- Store only metadata in SQLite - actual vector data is stored in memory-mapped files via WFMLEmbeddings

	rxDatabase:addTable(
		[[ CREATE TABLE embeddings(
			embeddingId TEXT PRIMARY KEY,      -- GUID for unique embedding identification
			docId TEXT NOT NULL,               -- Document ID
			contentId TEXT NOT NULL,           -- Content hash/ID of the model input
			modelName TEXT NOT NULL,           -- Model name
			modelVersion TEXT NOT NULL,        -- Model version
			dimensions INTEGER NOT NULL,       -- Number of dimensions
			quantization TEXT                  -- Quantization type (float32 int8 etc.)
		) ]] )

	-- Add indexes for efficient querying

	rxDatabase:addIndex [[ CREATE INDEX embeddings_docId ON embeddings( docId ) ]]
	rxDatabase:addIndex [[ CREATE INDEX embeddings_model ON embeddings( modelName, modelVersion ) ]]
	rxDatabase:addIndex [[ CREATE INDEX embeddings_contentId ON embeddings( contentId ) ]]

end

--------------------------------------------------------------------------------

return WFRxEmbeddingStoreSchema
