{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DerivingStrategies #-}
{-# LANGUAGE FlexibleInstances #-}
{-# LANGUAGE GeneralizedNewtypeDeriving #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE StandaloneDeriving #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TypeFamilies #-}

-- | The @random-write@ scenario for apecs 0.10.1, tuned.
--
-- 100000 single-entity lookups by id, in a deterministic shuffled order, each
-- mutating the component. Same workload as @random-access@, but the write has
-- to go back through 'set'; a read does not. The cache capacity is 131072
-- (next power of two above 100000), so the cache never spills during the loop.
module Main (main) where

import Apecs
import Control.Monad (forM_, replicateM, when)
import GHC.Clock (getMonotonicTimeNSec)
import qualified Data.Vector.Generic as G
import qualified Data.Vector.Generic.Mutable as GM
import qualified Data.Vector.Unboxed as U
import qualified Data.Vector.Unboxed.Mutable as UM
import Text.Printf (printf)

newtype Scalar = Scalar Float deriving (Show)
newtype instance U.Vector Scalar = V_Scalar (U.Vector Float)
newtype instance U.MVector s Scalar = MV_Scalar (U.MVector s Float)
deriving newtype instance GM.MVector U.MVector Scalar
deriving newtype instance G.Vector U.Vector Scalar
instance U.Unbox Scalar
instance Component Scalar where type Storage Scalar = UCache 131072 (Map Scalar)

makeWorld "World" [''Scalar]

nEntity, nRuns :: Int
nEntity = 100000
nRuns = 8

timeIt :: IO () -> IO Double
timeIt act = do
  t0 <- getMonotonicTimeNSec
  act
  t1 <- getMonotonicTimeNSec
  pure $ fromIntegral (t1 - t0)
       / fromIntegral nEntity

shuffle :: Int -> IO (UM.IOVector Int)
shuffle n = do
  v <- UM.generate n id
  let go !i !state
        | i <= 0 = pure ()
        | otherwise = do
            let state' = state * 6364136223846793005 + 1442695040888963407
                j = fromIntegral ((state' `div` 2097152) `mod` fromIntegral (i + 1))
            a <- UM.unsafeRead v i
            b <- UM.unsafeRead v j
            UM.unsafeWrite v i b
            UM.unsafeWrite v j a
            go (i - 1) state'
  go (n - 1) (0x5EED :: Int)
  pure v

main :: IO ()
main = do
  t0 <- getMonotonicTimeNSec
  w <- initWorld
  eids <- UM.new nEntity
  runSystem
    ( forM_ [0 .. nEntity - 1] $ \i -> do
        -- Dense ids in a fresh world: id == i, so the value goes in the spawn
        -- call instead of a second set.
        e <- newEntity (Scalar (fromIntegral i))
        let Entity eid = e
        liftIO (UM.unsafeWrite eids i eid)
    )
    w
  t1 <- getMonotonicTimeNSec
  let bld = fromIntegral (t1 - t0) :: Double
  order <- shuffle nEntity
  let writeAll = do
        let go !i !acc
              | i >= nEntity = pure acc
              | otherwise = do
                  j <- UM.unsafeRead order i
                  eid <- UM.unsafeRead eids j
                  Scalar v <- runSystem (get (Entity eid)) w
                  runSystem (set (Entity eid) (Scalar (v + 1))) w
                  go (i + 1) (acc + realToFrac v)
        go 0 (0 :: Double)
  ts <- replicateM nRuns (timeIt (writeAll >> pure ()))
  let checksum = do
        let go !i !acc
              | i >= 100 = pure acc
              | otherwise = do
                  j <- UM.unsafeRead order i
                  eid <- UM.unsafeRead eids j
                  Scalar v <- runSystem (get (Entity eid)) w
                  go (i + 1) (acc + realToFrac v)
        go 0 (0 :: Double)
  ck <- checksum
  printf "  checksum %.0f\n" (ck :: Double)
  let upd = minimum ts * fromIntegral nEntity
  printf "  random-write %6.3f ns/lookup  (build=%.0f, update=%.0f, checksum=%.0f)\n"
    (minimum ts :: Double) bld upd ck
  putStrLn "  reference (RESULTS.md): hecs random-write 15.371"