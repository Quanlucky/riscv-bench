package vexriscv.demo

import spinal.core._
import vexriscv.plugin._
import vexriscv.{VexRiscv, VexRiscvConfig, plugin}

import scala.collection.mutable.ArrayBuffer

/**
 * 极薄性能事件引出插件（零修改上游 VexRiscv 源码）：
 *   - perf_instret_inc : 最后一级流水线退休 1 条有效指令时拉高 1 拍
 *   - perf_stall_inc   : 流水线中任意有效指令因冒险/访存/乘除停顿时拉高
 *   - perf_flush_inc   : 流水线发生分支/跳转/异常冲刷时拉高
 */
class PerfCounterPlugin extends Plugin[VexRiscv] {
  override def build(pipeline: VexRiscv): Unit = {
    import pipeline._
    val instret = out(Bool()).setName("perf_instret_inc")
    val stall   = out(Bool()).setName("perf_stall_inc")
    val flush   = out(Bool()).setName("perf_flush_inc")

    instret := stages.last.arbitration.isFiring
    stall   := stages.map(s => s.arbitration.isValid && s.arbitration.isStuck).reduce(_ || _)
    flush   := stages.map(_.arbitration.flushNext).reduce(_ || _)
  }
}

/**
 * riscv-bench 统一 VexRiscv 生成器（锁定上游 SpinalHDL/VexRiscv，零改动官方核 RTL）。
 *
 * 与 PicoRV32 / Ibex 对齐的公平底座条件：
 *   - resetVector = 0x0000_0000（对齐 bench/common/start.S 与 riscv_test.h）
 *   - 无 ICache / DCache、无 MMU
 *   - IBusSimplePlugin (cmdForkPersistence=true) + DBusSimplePlugin 哈佛双总线
 *   - 经典 5 级有序流水线（IF / ID / EX / MEM / WB），默认全前递 + 桶形移位器
 *   - 所有变体端口列表完全一致，可直接通过 vexriscv_wrapper.sv 按宏切换
 *
 * 用法：
 *   # 一次性生成 4 个标准 ISA 变体（rv32i / rv32im / rv32ic / rv32imc）
 *   sbt "runMain vexriscv.demo.GenRiscvBench --out=<输出目录> --preset=all_isa"
 *
 *   # 或按单变量参数生成设计空间对比变体（如关前递、慢移位、开分支预测等）
 *   sbt "runMain vexriscv.demo.GenRiscvBench --out=<dir> --name=VexRiscv_rv32i_nobypass --bypass=false"
 */
object GenRiscvBench extends App {
  case class VariantCfg(
    name: String,
    withM: Boolean = false,
    fastMul: Boolean = true,
    withC: Boolean = false,
    bypass: Boolean = true,
    fastShifter: Boolean = true,
    prediction: BranchPrediction = NONE,
    earlyBranch: Boolean = false
  )

  def buildCpu(cfg: VariantCfg): VexRiscv = {
    val plugins = ArrayBuffer[Plugin[VexRiscv]](
      new IBusSimplePlugin(
        resetVector = 0x00000000l,
        cmdForkOnSecondStage = false,
        cmdForkPersistence = true,
        prediction = cfg.prediction,
        historyRamSizeLog2 = 8,
        catchAccessFault = true,
        compressedGen = cfg.withC
      ),
      new DBusSimplePlugin(
        catchAddressMisaligned = true,
        catchAccessFault = true,
        earlyInjection = false
      ),
      new CsrPlugin(CsrPluginConfig.smallest(0x00000020l)),
      new DecoderSimplePlugin(
        catchIllegalInstruction = true
      ),
      new RegFilePlugin(
        regFileReadyKind = plugin.SYNC,
        zeroBoot = false
      ),
      new IntAluPlugin,
      new SrcPlugin(
        separatedAddSub = false,
        executeInsertion = true
      ),
      if (cfg.fastShifter) new FullBarrelShifterPlugin(earlyInjection = false)
      else new LightShifterPlugin,
      new HazardSimplePlugin(
        bypassExecute           = cfg.bypass,
        bypassMemory            = cfg.bypass,
        bypassWriteBack         = cfg.bypass,
        bypassWriteBackBuffer   = cfg.bypass,
        pessimisticUseSrc       = false,
        pessimisticWriteRegFile = false,
        pessimisticAddressMatch = false
      ),
      new BranchPlugin(
        earlyBranch = cfg.earlyBranch,
        catchAddressMisaligned = true
      ),
      new PerfCounterPlugin
    )

    if (cfg.withM) {
      if (cfg.fastMul) {
        plugins += new MulPlugin
        plugins += new MulDivIterativePlugin(
          genMul = false,
          genDiv = true,
          mulUnrollFactor = 1,
          divUnrollFactor = 1,
          dhrystoneOpt = false
        )
      } else {
        plugins += new MulDivIterativePlugin(
          genMul = true,
          genDiv = true,
          mulUnrollFactor = 1,
          divUnrollFactor = 1,
          dhrystoneOpt = false
        )
      }
    }

    new VexRiscv(VexRiscvConfig(plugins = plugins.toList)).setDefinitionName(cfg.name)
  }

  def generateOne(outDir: String, cfg: VariantCfg): Unit = {
    println(s"[GenRiscvBench] Generating ${cfg.name}.v -> $outDir ($cfg)")
    SpinalConfig(
      targetDirectory = outDir,
      netlistFileName = s"${cfg.name}.v"
    ).generateVerilog(buildCpu(cfg))
  }

  def parsePrediction(s: String): BranchPrediction = s.toLowerCase match {
    case "none"           => NONE
    case "static"         => STATIC
    case "dynamic"        => DYNAMIC
    case "dynamic_target" => DYNAMIC_TARGET
    case other            => throw new IllegalArgumentException(s"Unknown prediction: $other")
  }

  val kv = args.collect {
    case a if a.startsWith("--") && a.contains("=") =>
      val idx = a.indexOf('=')
      a.substring(2, idx) -> a.substring(idx + 1)
  }.toMap

  val outDir = kv.getOrElse("out", ".")
  kv.get("preset") match {
    case Some("all_isa") =>
      val presets = Seq(
        VariantCfg("VexRiscv_rv32i",   withM = false, withC = false),
        VariantCfg("VexRiscv_rv32im",  withM = true,  withC = false),
        VariantCfg("VexRiscv_rv32ic",  withM = false, withC = true),
        VariantCfg("VexRiscv_rv32imc", withM = true,  withC = true)
      )
      presets.foreach(generateOne(outDir, _))
    case Some(other) =>
      throw new IllegalArgumentException(s"Unknown preset: $other (expected: all_isa)")
    case None =>
      val cfg = VariantCfg(
        name        = kv.getOrElse("name", "VexRiscv_rv32i"),
        withM       = kv.getOrElse("mul", "false").toBoolean,
        fastMul     = kv.getOrElse("mul_fast", "true").toBoolean,
        withC       = kv.getOrElse("compressed", "false").toBoolean,
        bypass      = kv.getOrElse("bypass", "true").toBoolean,
        fastShifter = kv.getOrElse("shifter", "full").toLowerCase != "light",
        prediction  = parsePrediction(kv.getOrElse("prediction", "none")),
        earlyBranch = kv.getOrElse("early_branch", "false").toBoolean
      )
      generateOne(outDir, cfg)
  }
}
